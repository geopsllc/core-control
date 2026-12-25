// Forging slots for 'ccontrol restart safe'. Reads the node's own public API;
// the delegate secret is only used here to derive its public key.
//
//   node slots.js plan      show the next turns and which gaps fit a restart
//   node slots.js wait      return (exit 0) when it's safe to restart
//   node slots.js recover   after a restart: wait until the node is live again
//
// Core orders a round's validators by votes (public key on ties), shuffles that
// list with sha256(round number), and the slot number picks the forger. So the
// next round's order is known ahead, unless a vote changes our rank.

const crypto = require("crypto");
const fs = require("fs");
const http = require("http");

const { API_PORT, CONFIG_DIR, CRYPTO_PATH, LOGS, RESTART_GAP } = process.env;
const MARGIN_SLOTS = 2;
const RECOVER_LIMIT = 20 * 60 * 1000;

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
    done(text, ms = Date.now() - this.since) {
        this.clear();
        console.log(`${green(utf8 ? "✔" : "+")} ${text} (${span(ms).replace(" 0", " ")})`);
    },
};

const get = (path) =>
    new Promise((resolve, reject) => {
        const req = http.get({ host: "127.0.0.1", port: API_PORT, path: `/api${path}`, timeout: 5000 }, (res) => {
            let body = "";
            res.on("data", (chunk) => (body += chunk));
            res.on("end", () => {
                if (res.statusCode === 404) return resolve(undefined);
                if (res.statusCode !== 200) return reject(new Error(`API answered ${res.statusCode}`));
                try {
                    resolve(JSON.parse(body).data);
                } catch (e) {
                    reject(e);
                }
            });
            res.on("error", reject);
        });
        req.on("timeout", () => req.destroy(new Error("API timeout")));
        req.on("error", reject);
    });

const ownKeys = () => {
    const { secrets } = JSON.parse(fs.readFileSync(`${CONFIG_DIR}/delegates.json`, "utf8"));
    if (!Array.isArray(secrets) || !secrets.length) {
        throw new Fatal("No delegate secret in delegates.json: nothing to protect, use 'ccontrol restart'.");
    }
    const { Identities } = require(CRYPTO_PATH);
    return secrets.map((secret) => Identities.PublicKey.fromPassphrase(secret));
};

const byVotes = (list) =>
    list
        .map((d) => ({ key: d.publicKey, votes: BigInt(d.votes) }))
        .sort((a, b) => (a.votes === b.votes ? (a.key < b.key ? -1 : 1) : a.votes > b.votes ? -1 : 1))
        .map((d) => d.key);

const shuffle = (keys, round) => {
    const order = [...keys];
    let seed = crypto.createHash("sha256").update(String(round)).digest();
    // The extra i++ of the outer loop is Core's own.
    for (let i = 0; i < order.length; i++) {
        for (let x = 0; x < 4 && i < order.length; i++, x++) {
            const j = seed[x] % order.length;
            [order[i], order[j]] = [order[j], order[i]];
        }
        seed = crypto.createHash("sha256").update(seed).digest();
    }
    return order;
};

let constants;
const lists = new Map();

const roundKeys = async (round) => {
    if (!lists.has(round)) {
        const delegates = await get(`/rounds/${round}/delegates`);
        if (!delegates || delegates.length !== constants.activeDelegates) return undefined;
        lists.set(round, byVotes(delegates));
    }
    return lists.get(round);
};

// The chain tip and our next turns, assuming no more missed blocks.
const look = async (keys, count) => {
    if (!constants) {
        const { constants: c } = await get("/node/configuration");
        constants = { ...c, epochMs: Date.parse(c.epoch), slotMs: c.blocktime * 1000 };
    }

    const size = constants.activeDelegates;
    const { height, timestamp, generator } = await get("/blocks/last");
    const slot = timestamp.epoch / constants.blocktime;
    const time = (s) => constants.epochMs + s * constants.slotMs;
    const roundOf = (h) => Math.floor((h - 1) / size) + 1;

    const live = await get("/delegates?limit=100");
    const top = byVotes(live.filter((d) => !d.isResigned)).slice(0, size);
    const names = live.filter((d) => keys.includes(d.publicKey)).map((d) => d.username);

    const tipKeys = await roundKeys(roundOf(height));
    const matches = !!tipKeys && shuffle(tipKeys, roundOf(height))[slot % size] === generator.publicKey;

    const turns = [];
    let round = roundOf(height + 1);
    let next = slot + 1;
    let left = round * size - height;
    const last = round + 12;
    let list = (await roundKeys(round)) || top;

    while (turns.length < count && round <= last) {
        const order = shuffle(list, round);
        for (let s = next; s < next + left; s++) {
            if (keys.includes(order[s % size])) turns.push({ slot: s, round, at: time(s) });
        }
        next += left;
        left = size;
        round++;
        list = top;
    }

    return {
        height,
        names,
        turns,
        matches,
        own: keys.includes(generator.publicKey),
        fresh: Date.now() - time(slot) < 2 * constants.slotMs,
        age: Date.now() - time(slot),
        round: roundOf(height + 1),
    };
};

const needMs = () => Number(RESTART_GAP) * 1000 + MARGIN_SLOTS * constants.slotMs;

const check = (state) => {
    if (!state.turns.length) {
        throw new Fatal("Your validator isn't in the top list, so it has no slots: use 'ccontrol restart'.");
    }
    if (!state.matches) {
        throw new Fatal("The calculated forging order doesn't match the last block, so the next slot is unknown.");
    }
};

const plan = async () => {
    const state = await look(ownKeys(), 7);
    check(state);

    console.log(`\nValidator ${cyan(state.names.join(", "))}, round ${state.round}, height ${state.height}`);
    console.log(`Restarts need ${span(needMs())} before the next slot (restart_gap ${RESTART_GAP}s + margin)\n`);

    const now = Date.now();
    const first = state.turns[0].at - now;
    if (first >= needMs() && state.fresh && !state.own) {
        console.log(`${green("Now")}: next slot in ${span(first)}, it would restart right away\n`);
    } else {
        console.log(`Now: next slot in ${span(first)}, it would wait\n`);
    }

    for (let i = 0; i < state.turns.length - 1; i++) {
        const gap = state.turns[i + 1].at - state.turns[i].at;
        // Restarting waits for one more block on top of ours.
        const ok = gap - constants.slotMs >= needMs();
        console.log(
            `${clock(state.turns[i].at)}  round ${state.turns[i].round}  then ${span(gap).padStart(7)} free  ${
                ok ? green("restart") : red("too short")
            }`,
        );
    }
    console.log("");
};

const wait = async () => {
    const keys = ownKeys();
    let height = 0;
    let announced = 0;
    let failures = 0;

    spinner.show("Reading the forging order");

    for (;;) {
        let state;
        try {
            const tip = await get("/blocks/last");
            if (tip.height === height) {
                await sleep(500);
                continue;
            }
            state = await look(keys, 2);
            failures = 0;
        } catch (e) {
            if (++failures < 10) {
                await sleep(2000);
                continue;
            }
            throw new Fatal(`The node's API on port ${API_PORT} doesn't answer: ${e.message}`);
        }

        height = state.height;
        check(state);
        const [turn, after] = state.turns;
        const free = turn.at - Date.now();

        // Needs a block after ours (ours is accepted) and a node at the tip.
        if (state.fresh && !state.own && free >= needMs()) {
            spinner.done(`Safe gap found: next slot at ${clock(turn.at)}, in ${span(free)}`);
            return;
        }
        if (!state.own && announced !== turn.slot) {
            announced = turn.slot;
            const gap = after ? `, then ${span(after.at - turn.at)} free` : "";
            const text = (ms) => `Waiting for a safe gap: next slot in ${span(ms)}${gap}`;
            spinner.show(() => text(turn.at - Date.now()), spinner.since);
            if (!tty) console.log(text(free));
        }
        await sleep(500);
    }
};

// Log lines (UTC) of a process since the restart, from the end of its log.
const logSince = (file, since) => {
    try {
        const fd = fs.openSync(`${LOGS}-${file}-out.log`, "r");
        const { size } = fs.fstatSync(fd);
        const tail = Buffer.alloc(Math.min(size, 262144));
        fs.readSync(fd, tail, 0, tail.length, size - tail.length);
        fs.closeSync(fd);
        return tail
            .toString()
            .split("\n")
            .map((text) => {
                const m = text.match(/(\d{4}-\d\d-\d\d) (\d\d:\d\d:\d\d\.\d{3})/);
                return { text, at: m ? Date.parse(`${m[1]}T${m[2]}Z`) : 0 };
            })
            .filter((l) => l.at > since);
    } catch {
        return [];
    }
};

// Core's startup as its log shows it: a step ends at the line with "end" in it.
const STEPS = [
    { text: "Starting the relay", end: "Verifying database integrity" },
    { text: "Verifying the database", end: "Verified database integrity" },
    { text: "Rebuilding the state", end: "Number of registered delegates" },
    { text: "Syncing the missed blocks", end: "100% in sync" },
];

const recover = async () => {
    const start = Number(process.argv[3]);
    const keys = ownKeys();
    let step = 0;
    let since = start;
    let synced = 0;
    let forger = 0;

    const finish = (at) => {
        spinner.done(STEPS[step].text, at - since);
        since = at;
        step++;
    };

    spinner.show(STEPS[0].text, start);

    while (Date.now() - start < RECOVER_LIMIT) {
        await sleep(1000);

        const relay = logSince("relay", start);
        while (step < STEPS.length) {
            const line = relay.find((l) => l.at >= since && l.text.includes(STEPS[step].end));
            if (!line) break;
            finish(line.at);
        }
        if (!forger) {
            const line = logSince("forger", start).find((l) => l.text.includes("Forger Manager started."));
            if (line) forger = line.at;
        }

        let text = forger ? "Waiting for the next block" : "Waiting for the forger";
        if (step < STEPS.length) {
            const part = relay.map((l) => l.text.match(/State Generation - Step (\d+ of \d+)/)).filter(Boolean).pop();
            text = STEPS[step].text + (step === 2 && part ? `, step ${part[1]}` : "");
        }
        spinner.show(text, since);

        let state;
        try {
            state = await look(keys, 1);
        } catch {
            continue; // The API is down while Core starts.
        }
        if (!state.fresh) continue;

        // The API only answers once the node is synced, whatever the log says.
        if (step < STEPS.length) {
            finish(Date.now());
            step = STEPS.length;
        }
        if (!synced) {
            synced = state.height;
        } else if (forger && state.height > synced) {
            spinner.done("Forger ready, new blocks arriving");
            console.log(`\n${green("Node is live again")} after ${span(Date.now() - start)} (forger ready after ${span(forger - start)})`);
            if (state.turns.length) {
                console.log(`Next slot at ${clock(state.turns[0].at)}, in ${span(state.turns[0].at - Date.now())}`);
            }
            return;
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
        const text = e.code === "ECONNREFUSED" ? `The node's API on port ${API_PORT} doesn't answer: is the relay running and synced?` : e.message;
        console.log(`\n${red(text)}\n`);
        process.exit(1);
    });
