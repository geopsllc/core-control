# Core v3 Management Tool - Ark Mainnet

## Installation

```sh
git clone https://github.com/geopsllc/core-control
cd core-control
./ccontrol.sh arg1 [arg2]
```

| arg1 | arg2 | Description |
| --- | --- | --- |
| `install` | `core` | Install Core |
| `update` | `core`/`self`/`check` | Update Core / Core-Control / Check |
| `remove` | `core`/`self` | Remove Core / Core-Control |
| `secret` | `set`/`clear` | Delegate Secret Set / Clear |
| `start` | `relay`/`forger`/`all` | Start Core Services |
| `restart` | `relay`/`forger`/`all` | Restart Core Services |
| `restart` | `safe [dry]` | Restart Between Forging Slots |
| `stop` | `relay`/`forger`/`all` | Stop Core Services |
| `status` | `relay`/`forger`/`all` | Show Core Services Status |
| `logs` | `relay`/`forger`/`all` | Show Core Logs |
| `system` | `info`/`update [force]` | System Info / Update |
| `config` | `reset` | Reset Config Files to Defaults |
| `database` | `clear` | Clear the Database |
| `rollback` | | Rollback to Specified Height |

## General
This is a Streamlined CLI-Based Core v3 Management Tool. 
- Installs fail2ban for ssh, and ufw allowing only ssh and the cores ports.
- For start/restart/stop/status/logs you can skip the 'all' argument as it's the default.
- For install/remove you can skip the 'core' argument as it's the default.
- For update you can skip the 'check' argument as it's the default.
- 'update core' ends with a 'restart safe' if the update succeeded (a relay without a forger restarts at once). Ctrl+C while
it waits skips only the restart. That restart also moves Core to a new Node.js version; other pm2 apps are not touched.
- 'restart safe' waits until your validator's next slot is at least 6 minutes away (restart_gap in project.conf), restarts
the relay and forger, and reports when the node is live again. 'restart safe dry' only shows the next slots. A late vote
change can still move a slot.
- For system you can skip the 'info' argument as it's the default.
- 'system update' is the same unattended upgrade as [sysup](https://github.com/geopsllc/sysup): no prompts, existing config
files kept, interrupted dpkg runs recovered, apt colors and progress bar in a terminal, and a note at the end if a reboot is needed. It skips refreshing the package lists
if that happened in the last 6 hours; 'system update force' always refreshes them.
- When setting a delegate secret just type your secret after the 'set' argument without quotes, or use 'secret set -' to keep
it out of the process list and shell history: it then reads the secret from stdin (e.g. `ccontrol secret set - < file`), or
asks for it without echoing it in a terminal. Core is not restarted: run 'ccontrol restart' when ready to load it.
- When doing a rollback just type the desired height after the 'rollback' argument.
- Rollback will stop the running processes, do the rollback and start the processes that were online.
- The script adds an alias named 'ccontrol' on first run. On your next shell login you'll be able to call the script from anywhere
using: ccontrol arg1 [arg2]. It also has autocomplete functionality for all possible arguments.
- Using the 'config reset' arguments will stop the core processes, delete your existing configs and replace them with the defaults.
If you're running a forger and/or have custom settings, you should add them again.
- Using the 'database clear' arguments will stop the core processes, wipe the database clean, and start the processes that were online before.
The end result is that your node will start syncing from 0.
- On first run the tool exposes the core-cli with the project name, e.g. ark for project Ark. It will be accessible after logout.
- Do not run as root!

## Changelog

### 4.5
- 'update core' restarts Core with 'restart safe' after a successful update
- a failed Core install is now reported, never restarted into, and 'update core' can be run again to retry it

### 4.4
- 'restart safe' restarts Core only when the next forging slot is far enough away, calculated from the round order;
'restart safe dry' shows the next slots without restarting

### 4.3
- 'update core' also switches Node.js when Core is already the latest version (and reinstalls Core for it)
- the Node.js step no longer reports a failure when pm2 was installed by ARK's own install script; if the switch really
fails, the update stops before changing Core

### 4.2
- 'update core' asks for sudo only to switch Node.js, so an update without a Node.js change runs unattended; without a
terminal it stops with one line, before changing anything, instead of waiting for a password
- 'secret set -' reads the delegate secret from stdin (hidden when typed), so it never shows in the process list

### 4.1
- updated nodejs to v24 (Core 3.14+); 'update core' moves existing nodes to v24 before reinstalling
- 'update core' no longer restarts Core; it tells you to restart it when ready
- install Core from the latest-node24 npm tag
- fixed dependency install on Ubuntu 22.04/24.04 (python -> python3, non-interactive apt)
- removed the plugin manager (round-monitor, rocket-boot) and 'restart safe'
- system update now matches sysup 0.4 (unattended full-upgrade, dpkg recovery, 6h package-list cache, 'force', reboot notice)
- all apt calls are non-interactive and wait for the dpkg lock (e.g. unattended-upgrades on a fresh server)
- system info: OS name from /etc/os-release; no empty MHz on VMs; no crash on CPUs without socket/core counts (ARM)
- removed unused global grunt-cli and pnpm; all global npm tools installed in one call
- progress: braille spinner with elapsed time, then a ✔/✖ line with the step time (ASCII without UTF-8)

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
