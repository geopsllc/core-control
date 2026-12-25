# Mainsail Management Tool - Mainsail Testnet

## Installation

```sh
git clone https://github.com/geopsllc/core-control -b ark-ms-test
cd core-control
./ccontrol.sh arg1 [arg2]
```

| arg1 | arg2 | Description |
| --- | --- | --- |
| `install` | `core` | Install Mainsail |
| `update` | `core`/`self`/`check` | Update Mainsail / Core-Control / Check |
| `remove` | `core`/`self` | Remove Mainsail / Core-Control |
| `secret` | `set`/`clear` | Validator Secret Set / Clear |
| `start` | | Start Mainsail |
| `restart` | | Restart Mainsail |
| `restart` | `safe [dry]` | Restart Between Proposer Turns |
| `stop` | | Stop Mainsail |
| `status` | | Show Mainsail Status |
| `logs` | | Show Mainsail Logs |
| `system` | `info`/`update [force]` | System Info / Update |
| `config` | `reset` | Reset Config Files to Defaults |
| `database` | `clear` | Clear the Database |

## General
This is a Streamlined CLI-Based Mainsail Management Tool for the Mainsail testnet.
- Installs Mainsail the standard way (as ArkEcosystem's install-testnet.sh): the pre-built `@mainsail/core` package from the
`rc` channel, installed globally with pnpm, plus the testnet config and snapshot from ArkEcosystem/mainsail-network-config.
- Node.js is managed with `n`, so you can switch versions with `sudo n <version>`; `update core` moves it to the version in
project.conf, reinstalls Mainsail so its native modules match, and restarts only the mainsail process (other pm2 apps
are not touched). It ends with a 'restart safe' if the update succeeded; Ctrl+C while it waits skips only the restart.
- `update core` asks for sudo only when it has to switch Node.js; otherwise it needs no root and runs unattended (no
terminal, no prompt). If it needs sudo with a password and there is no terminal, it stops and says so.
- Requires Ubuntu 22.04 or newer.
- Installs fail2ban for ssh, and ufw allowing only ssh, P2P (4000), the transaction pool API (4007) and the EVM API (4008).
- Mainsail runs as one pm2 process named `mainsail`; there is no separate relay and forger.
- For install/remove you can skip the 'core' argument as it's the default.
- For update you can skip the 'check' argument as it's the default.
- For system you can skip the 'info' argument as it's the default.
- 'system update' is the same unattended upgrade as [sysup](https://github.com/geopsllc/sysup): no prompts, existing config
files kept, interrupted dpkg runs recovered, apt colors and progress bar in a terminal, and a note at the end if a reboot is
needed. It skips refreshing the package lists if that happened in the last 6 hours; 'system update force' always refreshes them.
- The validator secret is your validator's BIP39 mnemonic (12 or 24 words), not your wallet passphrase. Type it after the 'set'
argument without quotes, or use 'secret set -' to keep it out of the process list and shell history: it then reads the
mnemonic from stdin (e.g. `ccontrol secret set - < file`), or asks for it without echoing it in a terminal. Leave it unset
for a relay-only node. If Mainsail is running, it is restarted to apply the change.
- The script adds an alias named 'ccontrol' on first run. On your next shell login you'll be able to call the script from anywhere
using: ccontrol arg1 [arg2]. It also has autocomplete functionality for all possible arguments.
- 'restart safe' waits until your validator has no turn for the next minute and the round has that long left (restart_gap
in project.conf), restarts Mainsail, and reports when the node is live again. 'restart safe dry' only shows the next turn.
- Using the 'config reset' arguments will stop Mainsail, delete your existing configs and publish the testnet defaults again.
If you're running a validator and/or have custom settings, you should add them again.
- Using the 'database clear' arguments will stop Mainsail, wipe its chain data, and start it again if it was online.
The node then starts over from the testnet snapshot.
- Ports 4000 (P2P) and 4007 (transaction pool API) must be reachable from the internet, in ufw and in any provider or
router firewall: since rc.10, peers drop a node whose transaction pool API doesn't answer, and it then misses its blocks.
'status' warns when the node stops committing blocks and can't find peers.
- The Mainsail public API server (`@mainsail/api` with PostgreSQL) is not installed.
- Do not run as root!

## Changelog

### 5.6
- 'update core' restarts Mainsail with 'restart safe' after a successful update; a failed install can be retried

### 5.5
- 'restart safe' restarts Mainsail only when your validator has no proposer turn coming up; 'restart safe dry' shows the
next turn without restarting

### 5.4
- removed the one-time rc.10 testnet reset migration from 'update core' and 'update check'

### 5.3
- README: ports 4000 and 4007 must be open to the internet (rc.10 peers check the transaction pool API)
- 'status' warns when the node stops committing blocks and can't find peers

### 5.2
- 'update core' moves a node to a reset testnet (as for rc.10, new genesis): stops Mainsail, updates it, clears the chain
data, publishes the new config and snapshot, keeps the validator key and .env, and starts it again if it was running
- 'update check' reports a reset testnet as stale ("testnet reset: new genesis")

### 5.1
- 'update core' asks for sudo only to switch Node.js, so an update without a Node.js change runs unattended; without a
terminal it stops with one line instead of waiting for a password
- 'secret set -' reads the validator mnemonic from stdin (hidden when typed), so it never shows in the process list;
the mnemonic is checked with the bip39 package of @mainsail/core and written as `mainsail config:forger:bip39` does

### 5.0
- ported to the Mainsail testnet (branch ark-ms-test): pnpm install of the pre-built @mainsail/core@rc, network config and
snapshot from ArkEcosystem/mainsail-network-config, single `mainsail` process, BIP39 validator secret
- removed rollback (not available in Mainsail) and the PostgreSQL install (only needed by the API server)
- nodejs v26
- steps that fail are reported as Failed and stop the install/update
- progress: braille spinner with elapsed time, then a ✔/✖ line with the step time (ASCII without UTF-8)


### 4.1
- updated nodejs to v24 (Core 3.14+); 'update core' moves existing nodes to v24 before reinstalling
- install Core from the latest-node24 npm tag
- fixed dependency install on Ubuntu 22.04/24.04 (python -> python3, non-interactive apt)
- removed the plugin manager (round-monitor, rocket-boot) and 'restart safe'
- system update now matches sysup 0.4 (unattended full-upgrade, dpkg recovery, 6h package-list cache, 'force', reboot notice)
- all apt calls are non-interactive and wait for the dpkg lock (e.g. unattended-upgrades on a fresh server)
- system info: OS name from /etc/os-release; no empty MHz on VMs
- removed unused global grunt-cli and pnpm; all global npm tools installed in one call

### 4.0
- updated for Core 4.0

### 3.1
- updated for Core 3.1
- removed plugin core-chameleon
- removed plugin productivity-statistics
- added plugin rocket-boot

### 3.0
- updated for Core 3.0
- fixes for Ubuntu 20.04
- fixes for plugin manager

#### 2.7
- minor fixes for 2.7

### 2.6.1
- add plugin core-chameleon
- remove plugin block-propagator

### 2.6
- updated for core 2.6
- updated nodejs to v12
- 'snapshot create' stops the core until done - enforced by ARK code change
- added jemalloc for better memory management

### 2.5.1
- added restart safe option
- use restart safe on update if all requirements are met
- added plugin manager
- snapshot now uses the core-snapshot interface

### 2.5
- updated for core 2.5

### 2.4
- fixed a bug in config reset
- added log level file
- renamed json rpc
- added wallet api
- updated for core 2.4

### 2.3
- added database clear functionality
- expose the core-cli as the project name
- added rollback functionality
- updated for core 2.3

### 2.2
- conversion for yarn package and core-cli
- updated for core 2.2

### 2.1
- made 'update core' a lot smarter
- bump version to match core major version
- added status argument to show process status

### 0.7
- added a splash of color
- added update check to show update availability
- the ccontrol alias now has autocomplete for all arguments
- refactored some operations for consistency
- core remove is now done with 'remove core'
- added self-remove as an otion with 'remove self'
- moved miscellaneous variables and checks to misc.sh
- core update is now done with 'update core'
- added self-update as an otion with 'update self'
- removed automatic self-update

### 0.6
- added delegate secret management
- added local snapshot management
- added process restart capability
- automatically adds alias 'ccontrol' on first run
- standardize the script name and alias to 'ccontrol'
- added hostname and IP data to system info
- Made error messages easier to understand
- added config reset capability

### 0.5
- added system update
- added logs display
- network name is now pulled from .env for simpler commands
- renamed main script to cc.sh
- added devbranch variable to project.conf
- added automatic tool update from git
- renamed uninstall to remove
- added fail2ban (with default ssh protection)
- added ufw with configuration for ssh and the core ports in use
- reconfigure sshd_config with PermitRootLogin prohibit-password
- added pm2 logrotate module
- pm2 now starts on boot and saves process state after start/stop

### 0.4
- added system information

### 0.3
- added mainnet and devnet update procedures

### 0.2
- refactored code with a config file for easy migration to core v2 bridgechains

### 0.1
- initial release

## Security

If you discover a security vulnerability within this package, please open an issue. All security vulnerabilities will be promptly addressed.

## Credits

- [All Contributors](../../contributors)
- [Georgi Stoyanov](https://github.com/geopsllc)

## License

[MIT](LICENSE) © [geopsllc](https://github.com/geopsllc)
