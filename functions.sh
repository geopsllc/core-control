#!/bin/bash

wrong_arguments () {

  echo -e "\nMissing: arg1 [arg2]\n"
  echo -e " ------------------------------------------------------------------------------"
  echo -e "| arg1     | arg2                         | Description                        |"
  echo -e " ------------------------------------------------------------------------------"
  echo -e "| install  | core                         | Install Mainsail                   |"
  echo -e "| update   | core / self / check          | Update Mainsail / ccontrol / Check |"
  echo -e "| remove   | core / self                  | Remove Mainsail / ccontrol         |"
  echo -e "| secret   | set / clear                  | Validator Secret Set / Clear       |"
  echo -e "| start    |                              | Start Mainsail                     |"
  echo -e "| restart  |                              | Restart Mainsail                   |"
  echo -e "| restart  | safe [dry]                   | Restart Between Proposer Turns     |"
  echo -e "| stop     |                              | Stop Mainsail                      |"
  echo -e "| status   |                              | Show Mainsail Status               |"
  echo -e "| logs     |                              | Show Mainsail Logs                 |"
  echo -e "| system   | info / update [force]        | System Info / Update               |"
  echo -e "| config   | reset                        | Reset Config Files to Defaults     |"
  echo -e "| database | clear                        | Clear the Database                 |"
  echo -e " ------------------------------------------------------------------------------\n"
  exit 1

}

pm2status () {

   echo $(pm2 describe $1 2>/dev/null | grep "status")

}

git_check () {

  git fetch > /dev/null 2>&1
  loc=$(git rev-parse --short @)
  rem=$(git rev-parse --short @{u})

  if [ "$loc" = "$rem" ]; then
    up2date="yes"
  else
    up2date="no"
  fi

}

installed () {

  [[ -d $data ]] && command -v mainsail > /dev/null 2>&1

}

core_version () {

  pnpm ls -g --json 2>/dev/null | jq -r --arg p "$package" '.[0].dependencies[$p].version // empty' 2>/dev/null

}

core_path () {

  pnpm ls -g --json 2>/dev/null | jq -r --arg p "$package" '.[0].dependencies[$p].path // empty' 2>/dev/null

}

npm_check () {

  corever=$(core_version)
  npmver=$(npm view $package@$channel version 2>/dev/null)

  if [ "$npmver" = "$corever" ]; then
    up2date="yes"
  else
    up2date="no"
  fi

}

online () {

  [ "$(pm2status $name | awk '{print $4}')" = "online" ]

}

start () {

  if online; then
    echo -e "\n${red}Mainsail already running. Skipping...${nc}"
  else
    mainsail core:start > /dev/null 2>&1
  fi

  if ! online; then
    echo -e "\n${red}Mainsail startup failed. Check '${cyan}ccontrol logs${red}'.${nc}"
  fi

  pm2 save > /dev/null 2>&1

}

restart () {

  if online; then
    pm2 restart $name > /dev/null 2>&1
  else
    echo -e "\n${red}Mainsail not running. Skipping...${nc}"
  fi

}

slots () {

  # slots.js with this node's settings (plan, wait or recover, see there).
  CORE_PATH="$(core_path)" DATA_DIR="$data" EVM_PORT="$evm_port" RESTART_GAP="$restart_gap" \
    LOG="$HOME/.pm2/logs/$name-out.log" node "$basedir/slots.js" "$@"

}

restart_safe () {

  # Restart only when this node has no proposer turn for a while ($restart_gap),
  # then wait until it's live again.
  if ! online; then
    echo -e "\n${red}Mainsail is not running. Use '${cyan}ccontrol start${red}' instead.${nc}\n"
    return 1
  fi

  echo -e "\n${cyan}Looking for a safe moment to restart (Ctrl+C cancels the restart)${nc}\n"
  slots wait || return 1

  local begin=$(date +%s%3N)
  local offset=$(stat -c %s "$HOME/.pm2/logs/$name-out.log")
  restart & spin "Restarting Mainsail" || return 2

  slots recover "$begin" "$offset" || return 2
  echo -e "\n${green}All Done!${nc}\n"

}

restart_updated () {

  # After 'update core': load the new version with a safe restart. Only the
  # mainsail process: other apps in pm2 are left alone. n replaces
  # /usr/local/bin/node in place, so the restart picks up the new Node.js.
  if ! online; then
    echo -e "${green}Mainsail updated.${nc} It isn't running: start it with '${cyan}ccontrol start${nc}'.\n"
    return 0
  fi

  # A relay has no proposer turn to protect.
  if [ -z "$(jq -r '.secrets[0] // empty' "$data/validators.json" 2>/dev/null)" ]; then
    restart & spin "Restarting Mainsail (no validator on this node)" "\n" || return 2
    return 0
  fi

  # 1 = it was not restarted, 2 = it was, but isn't live again yet.
  local rc=0
  restart_safe || rc=$?
  [ $rc -eq 1 ] && echo -e "${red}Mainsail updated, but not restarted. When ready, run '${cyan}ccontrol restart safe${red}' (or '${cyan}ccontrol restart${red}' to do it at once).${nc}\n"
  return $rc

}

stop () {

  if online; then
    mainsail core:stop > /dev/null 2>&1
  else
    echo -e "\n${red}Mainsail not running. Skipping...${nc}"
  fi

  pm2 save > /dev/null 2>&1

}

status () {

  echo -e -n "\n${cyan}mainsail${nc} v${cyan}$(core_version)${nc} "

  if online; then
    echo -e "status: ${green}online${nc}\n"
    sync_check
  else
    echo -e "status: ${red}offline${nc}\n"
  fi

}

sync_check () {

  # rc.10 peers keep a node only if its P2P port (4000) and transaction pool
  # API port (4007) answer from the internet; otherwise it gets no live
  # consensus messages and only catches up in bursts, missing its blocks.
  local log=$HOME/.pm2/logs/$name-out.log
  [ -f "$log" ] || return 0

  local last=$(grep "Committed block" "$log" | tail -n1 | sed -E 's/^.*\[([0-9-]+ [0-9:]+)\.[0-9]+\].*/\1/')
  [ -n "$last" ] || return 0

  local age=$(( $(date +%s) - $(date -d "$last" +%s 2>/dev/null || echo 0) ))

  if [ $age -gt 60 ] && tail -n 200 "$log" | grep -q "Couldn't find enough peers"; then
    echo -e "${red}No block committed for ${age}s and peers are missing: make sure ports ${p2p_port} (P2P) and${nc}"
    echo -e "${red}${txpool_port} (transaction pool API) are open to the internet (ufw and any provider firewall).${nc}\n"
  fi

}

logs () {

  pm2 logs $name

}

spin () {

  # Spinner with elapsed time while the last background job ($!) runs, then a
  # ✔/✖ line with the total time; returns that job's exit status.
  local pid=$! start=$SECONDS rc t ok bad frames
  local n=0

  if [[ "${LC_ALL:-${LC_CTYPE:-$LANG}}" =~ [Uu][Tt][Ff]-?8 ]]; then
    frames=(⠋ ⠙ ⠹ ⠸ ⠼ ⠴ ⠦ ⠧ ⠇ ⠏)
    ok="✔"
    bad="✖"
  else
    frames=('|' '/' '-' '\')
    ok="+"
    bad="x"
  fi

  if [ -t 1 ]; then
    printf '\e[?25l'
    trap 'printf "\e[?25h\n"; exit 130' INT
    while kill -0 $pid 2>/dev/null; do
      t=$(( SECONDS - start ))
      printf "\r${cyan}%s${nc} %s ${yellow}%dm %02ds${nc}" "${frames[n++ % ${#frames[@]}]}" "$1" $(( t / 60 )) $(( t % 60 ))
      sleep .1
    done
    printf '\r\e[K\e[?25h'
    trap - INT
  fi

  wait $pid
  rc=$?
  t=$(( SECONDS - start ))

  if [ $rc -eq 0 ]; then
    echo -e "${green}${ok}${nc} $1 ${yellow}($(( t / 60 ))m $(( t % 60 ))s)${nc}$2"
  else
    echo -e "${red}${bad} $1 failed${nc} ${yellow}($(( t / 60 ))m $(( t % 60 ))s)${nc}$2"
  fi

  return $rc

}

# Non-interactive apt (same settings as sysup): no debconf, ucf, needrestart or
# changelog prompts, keep existing config files, wait for the dpkg lock.
apt_env=(
  DEBIAN_FRONTEND=noninteractive
  DEBCONF_NONINTERACTIVE_SEEN=true
  UCF_FORCE_CONFFOLD=1
  NEEDRESTART_SUSPEND=1
  NEEDRESTART_MODE=l
  APT_LISTCHANGES_FRONTEND=none
)
apt_opts=(
  -y
  -o Dpkg::Options::=--force-confdef
  -o Dpkg::Options::=--force-confold
  -o DPkg::Lock::Timeout=600
)

need_sudo () {

  # Root for a step that needs it ($1): sudo without a password (NOPASSWD or
  # cached), or its prompt on a terminal. Unattended (no terminal) it stops with
  # one line instead of waiting for a password nobody can type.
  sudo -n true > /dev/null 2>&1 && return 0

  if ( : < /dev/tty ) > /dev/null 2>&1; then
    sudo -v && return 0
    echo -e "\n${red}sudo failed: $1 needs root.${nc}\n"
    exit 1
  fi

  echo -e "\n${red}$1 needs sudo with a password: run '${cyan}ccontrol $2${red}' in a terminal.${nc}\n"
  exit 1

}

apt_get () {

  # sysupdate sets apt_bin/apt_tty for apt's colors and progress bar on a terminal.
  sudo env "${apt_env[@]}" ${apt_bin:-apt-get} "${apt_opts[@]}" "${apt_tty[@]}" "$@" < /dev/null

}

apt_install () {

  apt_get install "$@" > /dev/null 2>&1

}


node_major () {

  node -v 2>/dev/null | sed -E 's/^v([0-9]+).*/\1/'

}

node_setup () {

  # Node.js $node_version with n (bootstrapping n itself if missing), then
  # pnpm in ~/.pnpm configured as in the Mainsail installer.
  if command -v n > /dev/null 2>&1; then
    sudo n $node_version > /dev/null 2>&1
  else
    curl -fsSL https://raw.githubusercontent.com/tj/n/master/bin/n | sudo bash -s $node_version > /dev/null 2>&1
  fi

  hash -r
  sudo npm install -g n npm@latest > /dev/null 2>&1

  npm config set allow-scripts=pnpm --location=user > /dev/null 2>&1
  npm install --prefix=$PNPM_HOME -g pnpm > /dev/null 2>&1 || return 1
  pnpm config set --global enable-global-virtual-store false > /dev/null 2>&1
  pnpm config set --global --json minimumReleaseAgeExclude '["@mainsail/*"]' > /dev/null 2>&1

}

locale_setup () {

  if ! locale -a | grep -qi '^en_US.utf-\?8$'; then
    apt_install locales
    sudo locale-gen en_US.UTF-8 > /dev/null 2>&1
    sudo update-locale LANG=en_US.UTF-8 > /dev/null 2>&1
  fi

  if ! grep -q 'en_US.UTF-8' $HOME/.bashrc; then
    echo 'export LC_ALL=en_US.UTF-8' >> $HOME/.bashrc
    echo 'export LANG=en_US.UTF-8' >> $HOME/.bashrc
    echo 'export LANGUAGE=en_US.UTF-8' >> $HOME/.bashrc
  fi

}

install_deps () {

  apt_install git curl apt-transport-https bc wget gnupg htop gawk systemd-timesyncd build-essential python-is-python3 python3-setuptools pkg-config libtool autoconf automake libpq-dev jq libjemalloc-dev || return 1
  sudo timedatectl set-ntp on > /dev/null 2>&1
  locale_setup

  if ! grep -q 'PNPM_HOME' $HOME/.bashrc; then
    echo 'export PNPM_HOME=$HOME/.pnpm' >> $HOME/.bashrc
    echo 'export PATH=$PATH:$PNPM_HOME/bin' >> $HOME/.bashrc
  fi

  node_setup || return 1

  pnpm add -g pm2 > /dev/null 2>&1 || return 1
  pm2 install pm2-logrotate > /dev/null 2>&1
  pm2 set pm2-logrotate:max_size 500M > /dev/null 2>&1
  pm2 set pm2-logrotate:compress true > /dev/null 2>&1
  pm2 set pm2-logrotate:retain 7 > /dev/null 2>&1

  local pm2startup="$(pm2 startup | tail -n1)"
  eval $pm2startup > /dev/null 2>&1
  pm2 save > /dev/null 2>&1

}

secure () {

  local ssh_port="22"
  local ssh_sys_port=$(cat /etc/ssh/sshd_config | grep ^Port | tail -1 | awk '{print $2}')
  if [[ "$ssh_port" != "$ssh_sys_port" && ! -z "$ssh_sys_port" ]]; then
    ssh_port=$ssh_sys_port
  fi

  apt_install ufw fail2ban
  sudo ufw allow ${ssh_port}/tcp > /dev/null 2>&1
  sudo ufw allow ${p2p_port}/tcp > /dev/null 2>&1
  sudo ufw allow ${txpool_port}/tcp > /dev/null 2>&1
  sudo ufw allow ${evm_port}/tcp > /dev/null 2>&1
  sudo ufw --force enable > /dev/null 2>&1
  sudo sed -i "/^PermitRootLogin/c PermitRootLogin prohibit-password" /etc/ssh/sshd_config > /dev/null 2>&1
  sudo systemctl restart ssh.service > /dev/null 2>&1 || sudo systemctl restart sshd.service > /dev/null 2>&1

}

add_core () {

  # Native packages pnpm may build, as allowed by the Mainsail installer.
  local builds="@mainsail/evm @chainsafe/blst bcrypto better-sqlite3 bstring lmdb msgpackr-extract nsfw protobufjs"
  local params="" p

  for p in $builds; do
    params="$params --allow-build=$p"
  done

  pnpm add -g $package@$channel $params > /dev/null 2>&1

}

publish_config () {

  # Network config and snapshot from ArkEcosystem/mainsail-network-config.
  local snap=$(curl -fsSL -H "Accept: application/vnd.github+json" "$netapi" | jq -r '.[] | select(.name | endswith(".compressed")) | .download_url' | head -n1)

  [ -n "$snap" ] || return 1

  mainsail config:publish:custom --app="$netconfig/app.json" --peers="$netconfig/peers.json" --crypto="$netconfig/crypto.json" --snapshot="$snap" --reset --overwrite > /dev/null 2>&1 || return 1

  mainsail env:set --key=MAINSAIL_P2P_HOST --value=0.0.0.0 > /dev/null 2>&1
  mainsail env:set --key=MAINSAIL_P2P_PORT --value=$p2p_port > /dev/null 2>&1
  mainsail env:set --key=MAINSAIL_API_TRANSACTION_POOL_HOST --value=0.0.0.0 > /dev/null 2>&1
  mainsail env:set --key=MAINSAIL_API_TRANSACTION_POOL_PORT --value=$txpool_port > /dev/null 2>&1
  mainsail env:set --key=MAINSAIL_API_EVM_HOST --value=0.0.0.0 > /dev/null 2>&1
  mainsail env:set --key=MAINSAIL_API_EVM_PORT --value=$evm_port > /dev/null 2>&1
  mainsail env:set --key=MAINSAIL_API_SYNC_ENABLED --value=false > /dev/null 2>&1

}

install_core () {

  add_core || return 1
  rm -rf $data $HOME/.local/state/mainsail/core $HOME/.local/share/mainsail/core > /dev/null 2>&1
  publish_config || return 1
  pnpm store prune > /dev/null 2>&1

}

update () {

  # After a Node.js switch, reinstall so native modules are rebuilt for it.
  if [ "$node_changed" = "yes" ]; then
    pnpm rm -g $package > /dev/null 2>&1
  fi

  add_core || return 1
  pnpm store prune > /dev/null 2>&1
  return 0

}

remove () {

  pm2 delete $name > /dev/null 2>&1
  pm2 save > /dev/null 2>&1
  pnpm rm -g $package > /dev/null 2>&1
  rm -rf $data > /dev/null 2>&1
  rm -rf $HOME/.cache/mainsail/core > /dev/null 2>&1
  rm -rf $HOME/.local/share/mainsail/core > /dev/null 2>&1
  rm -rf $HOME/.local/state/mainsail/core > /dev/null 2>&1
  rm -rf /tmp/$USER/mainsail > /dev/null 2>&1
  sudo ufw delete allow $p2p_port/tcp > /dev/null 2>&1
  sudo ufw delete allow $txpool_port/tcp > /dev/null 2>&1
  sudo ufw delete allow $evm_port/tcp > /dev/null 2>&1

}

config_reset () {

  stop > /dev/null 2>&1
  publish_config

}

sysinfo () {

  # Some CPUs (e.g. ARM, containers) don't report sockets/cores: fall back to nproc.
  local sockets="$(lscpu | grep "Socket(s):" | head -n1 | awk '{ printf $2 }')"
  local cps="$(lscpu | grep "Core(s) per socket:" | head -n1 | awk '{ printf $4 }')"
  local tpc="$(lscpu | grep "Thread(s) per core:" | head -n1 | awk '{ printf $4 }')"
  [[ "$sockets" =~ ^[0-9]+$ ]] || sockets=1
  [[ "$tpc" =~ ^[0-9]+$ ]] || tpc=1
  [[ "$cps" =~ ^[0-9]+$ ]] || cps=$(( $(nproc) / sockets / tpc ))
  local os="$(. /etc/os-release && echo "$PRETTY_NAME ")"
  local cpu="$(lscpu | grep "Model name" | head -n1 | awk '{ for (i=3;i<=NF;++i) printf $i " " }')"
  local mhz="$(lscpu | grep "CPU MHz:" | awk '{ printf $3 }' | cut -f1 -d".")"
  local maxmhz="$(lscpu | grep "CPU max MHz:" | awk '{ printf $4 }' | cut -f1 -d".")"
  local hn="$(hostname --fqdn)"
  local ips="$(hostname --all-ip-address)"

  echo -e "\n${cyan}System: ${nc}$os"
  w | head -n1

  echo -e "\n${cyan}CPU(s): ${nc}${sockets}x ${cpu}with $cps Cores and $[cps*tpc] Threads"
  echo -ne " ${cyan}Total: ${nc}$[sockets*cps] Cores and $[sockets*cps*tpc] Threads"
  if [ -n "$maxmhz" ]; then
    echo -e " @ ${maxmhz}MHz"
  elif [ -n "$mhz" ]; then
    echo -e " @ ${mhz}MHz"
  else
    echo
  fi

  echo -e "\n${cyan}Hostname: ${nc}$hn"
  echo -e " ${cyan}IP(s): ${nc}$ips"

  echo -e "${yellow}"
  free -h

  echo -e "${magenta}"
  df -h | grep -v tmpfs | grep -v udev | grep -v loop

  echo -e "${nc}"

}

sysupdate () {

  # Unattended full upgrade, as in sysup. $1 = "force" always refreshes package lists.
  local stamp="/var/lib/sysup/update-stamp"
  local aptstamp="/var/lib/apt/periodic/update-success-stamp"
  local maxage=6
  local now=$(date +%s)
  local age=""
  local f a
  local apt_bin="apt-get"
  local apt_tty=(-q)

  if [ -t 1 ]; then
    apt_bin="apt"
    apt_tty=(-o APT::Color=1 -o Dpkg::Progress-Fancy=1)
  fi

  if [ "$1" != "force" ]; then
    for f in $stamp $aptstamp; do
      [ -f $f ] || continue
      a=$(( now - $(stat -c %Y $f) ))
      if [[ $a -ge 0 && $a -lt $(( maxage * 3600 )) ]]; then
        age="$(( a / 3600 ))h $(( a % 3600 / 60 ))m"
        break
      fi
    done
  fi

  echo -e "${cyan}Recovering any interrupted package operations...${nc}"
  sudo env "${apt_env[@]}" dpkg --configure -a --force-confdef --force-confold < /dev/null
  apt_get -f install

  if [ -n "$age" ]; then
    echo -e "\n${cyan}Package lists updated $age ago (under ${maxage}h), skipping. Use '${nc}ccontrol system update force${cyan}' to refresh.${nc}"
  else
    echo -e "\n${cyan}Updating package lists...${nc}"
    apt_get --allow-releaseinfo-change update
    sudo mkdir -p $(dirname $stamp)
    sudo touch $stamp
  fi

  echo -e "\n${cyan}Upgrading packages...${nc}"
  apt_get full-upgrade

  echo -e "\n${cyan}Removing unused packages...${nc}"
  apt_get autoremove

  echo -e "\n${cyan}Cleaning package cache...${nc}"
  apt_get autoclean

  if [ -f /var/run/reboot-required ]; then
    if [ -s /var/run/reboot-required.pkgs ]; then
      echo -e "\n${red}A reboot is required to finish the upgrade for:${nc}"
      sort -u /var/run/reboot-required.pkgs | sed 's/^/    - /'
    else
      echo -e "\n${red}A reboot is required to finish the upgrade.${nc}"
    fi
  fi

  echo -e "\n${green}All Done!${nc}\n"

}

secret_clear () {

  jq '.secrets = []' $data/validators.json > validators.tmp && mv validators.tmp $data/validators.json

}

secret_set () {

  # Validator BIP39 mnemonic (12 or 24 words): checked with the bip39 package of
  # @mainsail/core and written to validators.json the way its config:forger:bip39
  # does, but handed over on stdin so it never shows in the process list.
  local scrt="$*"
  local js='
    const fs = require("fs");
    const { createRequire } = require("module");
    const [core, file] = process.argv.slice(1);
    const { validateMnemonic } = createRequire(fs.realpathSync(core) + "/package.json")("bip39");
    const bip39 = fs.readFileSync(0, "utf8");
    if (!validateMnemonic(bip39)) process.exit(1);
    const validators = JSON.parse(fs.readFileSync(file, "utf8"));
    validators.secrets = [bip39];
    fs.writeFileSync(file, JSON.stringify(validators) + "\n");
  '

  if [[ $# -ne 12 && $# -ne 24 ]] ||
     ! printf '%s' "$scrt" | node -e "$js" "$(core_path)" "$data/validators.json" > /dev/null 2>&1 ||
     [ "$(jq -r '.secrets[0] // empty' $data/validators.json 2>/dev/null)" != "$scrt" ]; then
    echo -e "\n${red}The validator mnemonic was not accepted (must be a valid 12 or 24 word BIP39 phrase).${nc}\n"
    exit 1
  fi

}

secret_read () {

  # 'secret set -': the mnemonic from stdin, words split on any whitespace.
  # Read by the shell itself (no command line to see); hidden when typed.
  if [ -t 0 ]; then
    read -r -s -a words -p "Validator mnemonic: "
    echo
  else
    read -r -d '' -a words
  fi

}

selfremove () {

  cd $HOME > /dev/null 2>&1
  rm -rf $basedir > /dev/null 2>&1
  sed -i '/ccontrol/d' $HOME/.bashrc > /dev/null 2>&1
  sed -i '/cccomp/d' $HOME/.bashrc > /dev/null 2>&1

}

update_info () {

  cd $basedir > /dev/null 2>&1
  git_check

  echo -e -n "\n${cyan}core-control${nc} v${cyan}${version}${nc} hash: ${cyan}${loc}${nc} status: "

  if [ "$up2date" = "yes" ]; then
    echo -e "${green}current${nc}\n"
  else
    echo -e "${red}stale${nc}\n"
  fi

  if installed; then

    npm_check

    echo -e -n "${cyan}mainsail${nc} v${cyan}${corever}${nc} remote ($channel): v${cyan}${npmver}${nc} status: "

    if [ "$up2date" = "yes" ]; then
      echo -e "${green}current${nc}\n"
    else
      echo -e "${red}stale${nc}\n"
    fi

  fi

}

db_clear () {

  # Clears the chain data; the snapshot stays in the config, so Mainsail
  # imports it again on the next start, as on a fresh install.
  local was_online="no"

  if online; then
    was_online="yes"
  fi

  stop > /dev/null 2>&1
  mainsail env:paths:clear --data > /dev/null 2>&1

  if [ "$was_online" = "yes" ]; then
    start > /dev/null 2>&1
  fi

}
