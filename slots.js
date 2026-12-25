// Proposer turns for 'ccontrol restart safe'. Reads the node's own EVM API and
// log; the validator mnemonic is only used here to derive its public key.
//
//   node slots.js plan               show the next turn and what a restart would do
//   node slots.js wait               return (exit 0) when it's safe to restart
//   node slots.js recover ms offset  after a restart: wait until the node is live again
//                                    (time of the restart, log size before it)
//
// A round's validators propose in list order, one after another, and a missed
// turn passes to the next one. The next round's list is drawn at random when the
// round ends, so only the turns left in the running round are certain: past
// them, our turn may be the first of the next round.

const fs = require("fs");
const http = require("http");
const path = require("path");
const { pathToFileURL } = require("url");

const { CORE_PATH, DATA_DIR, EVM_PORT, LOG, RESTART_GAP } = process.env;
const CONSENSUS = "0x535B3D7A252fa034Ed71F0C53ec0C6F784cB64E1";
const GET_ROUND_VALIDATORS = "0xa250eaf1";
const MARGIN_TURNS = 2;
const RECOVER_LIMIT = 10 * 60 * 1000;

const red = (s) => `\x1b[0;31m${s}\x1b[0m`;
const green = (s) => `\x1b[0;32m${s}\x1b[0m`;
const cyan = (s) => `\x1b[0;36m${s}\x1b[0m`;

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
const clock = (ms) => new Date(ms).toTimeString().slice(0, 8);
const span = (ms) => {
    const s = Math.max(0, Math.round(ms / 1000));
    return `${Math.floor(s / 60)}m ${String(s % 60).padStart(2, "0")}s`;
};

class Fatal extends Error {}

// Same look as spin() in functions.sh, with a text that can change. Without a
// terminal only the finished steps are printed.
const tty = process.stdout.isTTY;
const utf8 = /utf-?8/i.test(process.env.LC_ALL || process.env.LC_CTYPE || process.env.LANG || "");
const frames = utf8 ? [..."⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏"] : ["|", "/", "-", "\\"];
const spinner = {
    text: "",
    since: 0,
    frame: 0,
    timer: undefined,
    show(text, since = Date.now()) {
        this.text = text;
        this.since = since;
        if (!tty || this.timer) return;
        process.stdout.write("\x1b[?25l");
        this.timer = setInterval(() => {
            const text = typeof this.text === "function" ? this.text() : this.text;
            const mark = cyan(frames[this.frame++ % frames.length]);
            process.stdout.write(`\r\x1b[K${mark} ${text} \x1b[0;33m${span(Date.now() - this.since)}\x1b[0m`);
        }, 100);
    },
    clear() {
        if (!this.timer) return;
        clearInterval(this.timer);
        this.timer = undefined;
        process.stdout.write("\r\x1b[K\x1b[?25h");
    },
    done(text) {
        this.clear();
        console.log(`${green(utf8 ? "✔" : "+")} ${text} (${span(Date.now() - this.since).replace(" 0", " ")})`);
    },
};

const rpc = (method, params) =>
    new Promise((resolve, reject) => {
        const req = http.request(
            {
                host: "127.0.0.1",
                port: EVM_PORT,
                path: "/api",
                method: "POST",
                headers: { "content-type": "application/json" },
                timeout: 5000,
            },
            (res) => {
                let body = "";
                res.on("data", (chunk) => (body += chunk));
                res.on("error", reject);
                res.on("end", () => {
                    try {
                        const { result, error } = JSON.parse(body);
                        if (error || result === undefined || result === null) throw new Error(error?.message ?? "empty answer");
                        resolve(result);
                    } catch (e) {
                        reject(e);
                    }
                });
            },
        );
        req.on("timeout", () => req.destroy(new Error("EVM API timeout")));
        req.on("error", reject);
        req.end(JSON.stringify({ jsonrpc: "2.0", id: 1, method, params }));
    });

const ownKey = async () => {
    const { secrets } = JSON.parse(fs.readFileSync(`${DATA_DIR}/validators.json`, "utf8"));
    if (!Array.isArray(secrets) || !secrets.length) {
        throw new Fatal("No validator secret on this node: nothing to protect, use 'ccontrol restart'.");
    }
    // The node's own derivation, from the installed @mainsail packages.
    const file = path.join(path.dirname(fs.realpathSync(CORE_PATH)), "crypto-key-pair-bls12-381/distribution/pair.js");
    const { KeyPairFactory } = await import(pathToFileURL(file).href);
    return (await new KeyPairFactory().fromMnemonic(secrets[0])).publicKey.toLowerCase();
};

// getRoundValidators() -> [{ address, key }] in proposer order.
const roundValidators = async () => {
    const hex = (await rpc("eth_call", [{ to: CONSENSUS, data: GET_ROUND_VALIDATORS }, "latest"])).slice(2);
    const word = (i) => hex.slice(i * 64, i * 64 + 64);
    const number = (i) => Number.parseInt(word(i), 16);
    const base = number(0) / 32;
    const list = Array.from({ length: number(base) }, (_, i) => {
        const at = base + 1 + number(base + 1 + i) / 32; // address, offset of its data
        const data = at + number(at + 1) / 32; // four numbers, then the offset of the BLS key
        const key = data + number(data + 4) / 32;
        const start = (key + 1) * 64;
        return { address: `0x${word(at).slice(24)}`.toLowerCase(), key: hex.slice(start, start + number(key) * 2).toLowerCase() };
    });
    // Never mistake an unreadable list for "not our turn".
    if (!list.length || !list.every((v) => /^[0-9a-f]{96}$/.test(v.key))) {
        throw new Fatal("The round's validator list can't be read, so the next turn is unknown.");
    }
    return list;
};

// First and last block of the round a block belongs to: round sizes start at
// their milestone.
let sizes;
const roundOf = (height) => {
    if (!sizes) {
        const { milestones } = JSON.parse(fs.readFileSync(`${DATA_DIR}/crypto.json`, "utf8"));
        sizes = milestones.filter((m) => m.roundValidators > 0).map((m) => ({ from: m.height, size: m.roundValidators }));
    }
    const { from, size } = sizes.filter((s) => s.from <= height).pop();
    const first = height - ((height - from) % size);
    return { first, last: first + size - 1, size };
};

const readLog = (from) => {
    const fd = fs.openSync(LOG, "r");
    try {
        const { size } = fs.fstatSync(fd);
        const start = from === undefined ? Math.max(0, size - 65536) : from > size ? 0 : from; // smaller: rotated
        const data = Buffer.alloc(size - start);
        fs.readSync(fd, data, 0, data.length, start);
        return data.toString().replace(/\x1b\[[0-9;]*m/g, "").split("\n");
    } finally {
        fs.closeSync(fd);
    }
};

// The turns the node announced: ">> Starting new round: 25,881,325/0 with proposer: 0x..."
const announced = () =>
    readLog()
        .map((l) => l.match(/Starting new round: ([\d,]+)\/(\d+) with proposer: (0x[0-9a-fA-F]{40})/))
        .filter(Boolean)
        .map((m) => ({ height: Number(m[1].replace(/,/g, "")), round: Number(m[2]), address: m[3].toLowerCase() }));

// Where the chain is and how many turns are certainly not ours. undefined while
// the log and the API are a block apart.
const look = async (own) => {
    const block = await rpc("eth_getBlockByNumber", ["latest", false]);
    const tip = Number(block.number);
    const tipAt = Number(block.timestamp) * 1000;
    const list = await roundValidators();
    const turns = announced();
    const now = turns.at(-1);
    if (!now || now.height !== tip + 1) return undefined;

    const { first, last, size } = roundOf(now.height);
    const at = list.findIndex((v) => v.address === now.address);
    if (list.length !== size || at < 0) throw new Fatal("The round's validators don't match the running block, so the next turn is unknown.");

    const before = turns.at(-2);
    if (before && before.height >= first && list[(list.findIndex((v) => v.address === before.address) + 1) % size].address !== now.address) {
        throw new Fatal("The proposers don't follow the round's order, so the next turn is unknown.");
    }

    const mine = list.findIndex((v) => v.key === own);
    const away = mine < 0 ? Infinity : (mine - at + size) % size; // turns until ours, 0 = now
    const left = last - now.height + 1; // blocks left in this round, the running one included
    const time = (turn) => tipAt + (turn + 1) * 8000;

    return {
        height: now.height,
        address: mine < 0 ? undefined : list[mine].address,
        away,
        left,
        time,
        ours: away < left, // else the next round decides
        free: time(Math.min(away, left)) - Date.now(),
        fresh: now.round === 0 && Date.now() - tipAt < 12000,
    };
};

const needMs = () => Number(RESTART_GAP) * 1000 + MARGIN_TURNS * 8000;
// Our block, or the round's last one: the next order is drawn with it.
const nextAt = (s) => s.time(s.ours ? s.away : s.left - 1);
const next = (s) => `${s.ours ? "you propose" : "the next round is drawn"} at ${clock(nextAt(s))}`;

const settle = async (own) => {
    for (let i = 0; i < 40; i++) {
        const state = await look(own);
        if (state) return state;
        await sleep(500);
    }
    throw new Fatal("The node isn't following the chain: check 'ccontrol status'.");
};

const plan = async () => {
    const s = await settle(await ownKey());
    const need = Math.ceil(needMs() / 8000);

    console.log(`\nValidator ${cyan(s.address ?? "not in this round")}, height ${s.height}, ${s.left} blocks left in the round`);
    console.log(`Restarts need ${span(needMs())} without a turn of ours (restart_gap ${RESTART_GAP}s + margin)\n`);
    if (s.ours) console.log(`Next turn: ${clock(s.time(s.away))}, in ${span(s.time(s.away) - Date.now())}`);
    else console.log(`No more turn in this round. The next order is drawn at ${clock(nextAt(s))}, in ${span(nextAt(s) - Date.now())}`);

    if (s.fresh && s.free >= needMs()) {
        console.log(`${green("Now")}: it would restart right away\n`);
    } else if (s.ours && s.left - s.away - 1 >= need) {
        console.log(`Now: it would wait and restart after that turn\n`);
    } else {
        console.log(`Now: it would wait for the next round's order\n`);
    }
};

const wait = async () => {
    const own = await ownKey();
    let told = "";
    let failures = 0;

    spinner.show("Reading the proposer order");

    for (;;) {
        let state;
        try {
            state = await settle(own);
            failures = 0;
        } catch (e) {
            if (e instanceof Fatal || ++failures >= 10) {
                throw e instanceof Fatal ? e : new Fatal(`The node's EVM API on port ${EVM_PORT} doesn't answer: ${e.message}`);
            }
            await sleep(1000);
            continue;
        }

        if (state.fresh && state.free >= needMs()) {
            spinner.done(`Safe to restart: ${next(state)}, in ${span(nextAt(state) - Date.now())}`);
            return;
        }
        spinner.show(() => `Waiting for a safe moment: ${next(state)}, in ${span(nextAt(state) - Date.now())}`, spinner.since);
        if (!tty && told !== next(state)) {
            told = next(state);
            console.log(`Waiting: ${told}, in ${span(nextAt(state) - Date.now())}`);
        }
        await sleep(1000);
    }
};

const recover = async () => {
    const start = Number(process.argv[3]);
    const offset = Number(process.argv[4]);
    const own = await ownKey();
    let started = false;

    spinner.show("Starting Mainsail", start);

    while (Date.now() - start < RECOVER_LIMIT) {
        await sleep(250);
        try {
            const log = readLog(offset);
            if (!started && log.some((l) => l.includes("P2P Server started"))) {
                started = true;
                spinner.done("Starting Mainsail");
                spinner.show("Finding peers and catching up");
            }
            // A block after the start, and the chain's newest one.
            if (!started || !log.slice(log.findLastIndex((l) => l.includes("P2P Server started"))).some((l) => l.includes("Committed block"))) continue;
            const state = await look(own);
            if (!state?.fresh) continue;

            spinner.done("New blocks arriving");
            console.log(`\n${green("Node is live again")} after ${span(Date.now() - start)}`);
            const found = log.map((l) => l.match(/A total of (\d+) validator/)).filter(Boolean).pop();
            if (found && found[1] === "0") console.log(red("Mainsail found no validator on this node: check 'ccontrol secret set'."));
            console.log(`${state.ours ? "Next turn" : "Next round's order"} at ${clock(nextAt(state))}, in ${span(nextAt(state) - Date.now())}`);
            return;
        } catch (e) {
            if (e instanceof Fatal) throw e;
            // The API is down while Mainsail starts.
        }
    }
    throw new Fatal(`Not back after ${span(RECOVER_LIMIT)}: check 'ccontrol logs'.`);
};

const run = { plan, wait, recover }[process.argv[2]];

process.on("SIGINT", () => {
    spinner.clear();
    console.log(process.argv[2] === "wait" ? "Cancelled, nothing was changed.\n" : "Stopped watching.\n");
    process.exit(130);
});

Promise.resolve()
    .then(run)
    .catch((e) => {
        spinner.clear();
        const text = e.code === "ECONNREFUSED" ? `The node's EVM API on port ${EVM_PORT} doesn't answer: is Mainsail running?` : e.message;
        console.log(`\n${red(text)}\n`);
        process.exit(1);
    });
