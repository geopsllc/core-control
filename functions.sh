#!/bin/bash

wrong_arguments () {

  echo -e "\nMissing: arg1 [arg2]\n"
  echo -e " ------------------------------------------------------------------------------"
  echo -e "| arg1     | arg2                         | Description                        |"
  echo -e " ------------------------------------------------------------------------------"
  echo -e "| install  | core                         | Install Core                       |"
  echo -e "| update   | core / self / check          | Update Core / Core-Control / Check |"
  echo -e "| remove   | core / self                  | Remove Core / Core-Control         |"
  echo -e "| secret   | set / clear                  | Delegate Secret Set / Clear        |"
  echo -e "| start    | relay / forger / all         | Start Core Services                |"
  echo -e "| restart  | relay / forger / all         | Restart Core Services              |"
  echo -e "| restart  | safe [dry]                   | Restart Between Forging Slots      |"
  echo -e "| stop     | relay / forger / all         | Stop Core Services                 |"
  echo -e "| status   | relay / forger / all         | Show Core Services Status          |"
  echo -e "| logs     | relay / forger / all         | Show Core Logs                     |"
  echo -e "| system   | info / update [force]        | System Info / Update               |"
  echo -e "| config   | reset                        | Reset Config Files to Defaults     |"
  echo -e "| database | clear                        | Clear the Database                 |"
  echo -e "| rollback |                              | Rollback to Specified Height       |"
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

npm_check () {

  # Not read yet if an earlier update left no Core behind (see misc.sh).
  [ -n "$npmver" ] || npmver=$(npm view $repo/$package version 2>/dev/null)

  if [ "$npmver" = "$corever" ]; then
    up2date="yes"
  else
    up2date="no"
  fi

}

setefile () {

  local envFile="$config/.env"

  if [ -f $envFile ]; then
    rm $envFile
  fi

  touch "$envFile"

  echo "CORE_LOG_LEVEL=$log_level" >> "$envFile" 2>&1
  echo "CORE_LOG_LEVEL_FILE=$log_level" >> "$envFile" 2>&1
  echo "CORE_DB_HOST=localhost" >> "$envFile" 2>&1
  echo "CORE_DB_PORT=5432" >> "$envFile" 2>&1
  echo "CORE_DB_USERNAME=$USER" >> "$envFile" 2>&1
  echo "CORE_DB_PASSWORD=password" >> "$envFile" 2>&1
  echo "CORE_DB_DATABASE=${name}_$network" >> "$envFile" 2>&1
  echo "CORE_P2P_HOST=0.0.0.0" >> "$envFile" 2>&1
  echo "CORE_P2P_PORT=$p2p_port" >> "$envFile" 2>&1
  echo "CORE_API_HOST=0.0.0.0" >> "$envFile" 2>&1
  echo "CORE_API_PORT=$api_port" >> "$envFile" 2>&1
  echo "CORE_WEBHOOKS_HOST=0.0.0.0" >> "$envFile" 2>&1
  echo "CORE_WEBHOOKS_PORT=$wh_port" >> "$envFile" 2>&1

}

start () {

  local secrets=$(cat $config/delegates.json | jq -r '.secrets')

  if [ "$1" = "all" ]; then

    local fstatus=$(pm2status "${name}-forger" | awk '{print $4}')
    local rstatus=$(pm2status "${name}-relay" | awk '{print $4}')

    if [ "$rstatus" != "online" ]; then
      pm2 --name "${name}-relay" start $core/core/bin/run -- relay:run --network $network --token $name > /dev/null 2>&1
    else
      echo -e "\n${red}Process relay already running. Skipping...${nc}"
    fi

    if [ "$secrets" = "[]" ]; then
      echo -e "\n${red}Delegate secret is missing. Forger start aborted!${nc}"
    elif [ "$fstatus" != "online" ]; then
      pm2 --name "${name}-forger" start $core/core/bin/run -- forger:run --network $network --token $name > /dev/null 2>&1
    else
      echo -e "\n${red}Process forger already running. Skipping...${nc}"
    fi

    local rstatus=$(pm2status "${name}-relay" | awk '{print $4}')

    if [ "$rstatus" != "online" ]; then
      echo -e "\n${red}Process startup failed.${nc}"
    fi

  else

    local pstatus=$(pm2status "${name}-$1" | awk '{print $4}')

    if [[ "$secrets" = "[]" && "$1" = "forger" ]]; then
      echo -e "\n${red}Delegate secret is missing. Forger start aborted!${nc}"
    elif [ "$pstatus" != "online" ]; then
      pm2 --name "${name}-$1" start $core/core/bin/run -- ${1}:run --network $network --token $name > /dev/null 2>&1
    else
      echo -e "\n${red}Process $1 already running. Skipping...${nc}"
    fi

    local pstatus=$(pm2status "${name}-$1" | awk '{print $4}')

    if [[ "$pstatus" != "online" && "$1" = "relay" ]]; then
      echo -e "\n${red}Process startup failed.${nc}"
    fi

  fi

  pm2 save > /dev/null 2>&1

}

restart () {

  if [ "$1" = "all" ]; then

    local fstatus=$(pm2status "${name}-forger" | awk '{print $4}')
    local rstatus=$(pm2status "${name}-relay" | awk '{print $4}')

    if [ "$rstatus" = "online" ]; then
      pm2 restart ${name}-relay > /dev/null 2>&1
    else
      echo -e "\n${red}Process relay not running. Skipping...${nc}"
    fi

    if [ "$fstatus" = "online" ]; then
      pm2 restart ${name}-forger > /dev/null 2>&1
    else
      echo -e "\n${red}Process forger not running. Skipping...${nc}"
    fi

  else

    local pstatus=$(pm2status "${name}-$1" | awk '{print $4}')

    if [ "$pstatus" = "online" ]; then
      pm2 restart ${name}-$1 > /dev/null 2>&1
    else
      echo -e "\n${red}Process $1 not running. Skipping...${nc}"
    fi

  fi

}

slots () {

  # slots.js with this node's settings (plan, wait or recover, see there).
  local crypto="$core/packages/crypto"
  [ -d "$crypto" ] || crypto="$core/crypto"

  API_PORT="$api_port" CONFIG_DIR="$config" CRYPTO_PATH="$crypto" RESTART_GAP="$restart_gap" \
    LOGS="$HOME/.pm2/logs/$name" node "$basedir/slots.js" "$@"

}

restart_safe () {

  # Restart relay and forger only when the next forging slot is far enough away
  # ($restart_gap), then wait until the node is live again.
  local fstatus=$(pm2status "${name}-forger" | awk '{print $4}')
  local rstatus=$(pm2status "${name}-relay" | awk '{print $4}')

  if [[ "$rstatus" != "online" || "$fstatus" != "online" ]]; then
    echo -e "\n${red}Relay and forger must both be running. Use '${cyan}ccontrol restart${red}' or '${cyan}ccontrol start${red}' instead.${nc}\n"
    return 1
  fi

  echo -e "\n${cyan}Waiting for a gap long enough to restart (Ctrl+C cancels the restart)${nc}\n"
  slots wait || return 1

  local start=$(date +%s%3N)
  restart all & spin "Restarting Core" || return 2
  echo -e "\n${cyan}Core is starting (Ctrl+C only stops watching)${nc}\n"
  slots recover "$start" || return 2
  echo -e "\n${green}All Done!${nc}\n"

}

restart_updated () {

  # After 'update core': load the new version with a safe restart. A relay on its
  # own has no forging slot to protect.
  local fstatus=$(pm2status "${name}-forger" | awk '{print $4}')
  local rstatus=$(pm2status "${name}-relay" | awk '{print $4}')

  if [[ "$rstatus" != "online" && "$fstatus" != "online" ]]; then
    echo -e "${green}Core updated.${nc} It isn't running: start it with '${cyan}ccontrol start${nc}'.\n"
    return 0
  fi

  if [[ "$rstatus" = "online" && "$fstatus" != "online" ]]; then
    restart relay & spin "Restarting the relay (no forger running)" "\n" || return 2
    return 0
  fi

  # 1 = it was not restarted, 2 = it was, but isn't live again yet.
  local rc=0
  restart_safe || rc=$?
  [ $rc -eq 1 ] && echo -e "${red}Core updated, but not restarted. When ready, run '${cyan}ccontrol restart safe${red}' (or '${cyan}ccontrol restart${red}' to do it at once).${nc}\n"
  return $rc

}

stop () {

  if [ "$1" = "all" ]; then

    local fstatus=$(pm2status "${name}-forger" | awk '{print $4}')
    local rstatus=$(pm2status "${name}-relay" | awk '{print $4}')

    if [ "$rstatus" = "online" ]; then
      pm2 stop ${name}-relay > /dev/null 2>&1
    else
      echo -e "\n${red}Process relay not running. Skipping...${nc}"
    fi

    if [ "$fstatus" = "online" ]; then
      pm2 stop ${name}-forger > /dev/null 2>&1
    else
      echo -e "\n${red}Process forger not running. Skipping...${nc}"
    fi

  else

    local pstatus=$(pm2status "${name}-$1" | awk '{print $4}')

    if [ "$pstatus" = "online" ]; then
      pm2 stop ${name}-$1 > /dev/null 2>&1
    else
      echo -e "\n${red}Process $1 not running. Skipping...${nc}"
    fi

  fi

  pm2 save > /dev/null 2>&1

}

status () {

  echo -e -n "\n${cyan}${name}-core${nc} v${cyan}${corever}${nc} "

  if [ "$1" = "all" ]; then

    local fstatus=$(pm2status "${name}-forger" | awk '{print $4}')
    local rstatus=$(pm2status "${name}-relay" | awk '{print $4}')

    if [ "$rstatus" = "online" ]; then
      echo -ne "relay: ${green}online${nc} "
    else
      echo -ne "relay: ${red}offline${nc} "
    fi

    if [ "$fstatus" = "online" ]; then
      echo -e "forger: ${green}online${nc}\n"
    else
      echo -e "forger: ${red}offline${nc}\n"
    fi

  else

    local pstatus=$(pm2status "${name}-$1" | awk '{print $4}')

    if [ "$pstatus" = "online" ]; then
      echo -e "$1: ${green}online${nc}\n"
    else
      echo -e "$1: ${red}offline${nc}\n"
    fi

  fi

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

  # Install Node.js $node_version with n (bootstrapping n itself if missing),
  # then the global tools Core needs: n, pm2, yarn (classic) and lerna. A tool
  # installed another way (ARK's install script puts pm2 there with yarn, yarn
  # with apt) is left alone: npm refuses to overwrite it.
  # Fails only if Node.js $node_version isn't the one in use afterwards or a
  # tool is missing.
  local tool root

  if command -v n > /dev/null 2>&1; then
    sudo n $node_version > /dev/null 2>&1
  else
    curl -fsSL https://raw.githubusercontent.com/tj/n/master/bin/n | sudo bash -s $node_version > /dev/null 2>&1
  fi

  hash -r
  [ "$(node_major)" = "$node_version" ] || return 1

  root=$(sudo npm root -g 2>/dev/null)

  for tool in n pm2 yarn lerna; do
    if [ -d "$root/$tool" ] || ! command -v $tool > /dev/null 2>&1; then
      sudo npm install -g $tool > /dev/null 2>&1
    fi
    hash -r
    command -v $tool > /dev/null 2>&1 || return 1
  done

}

install_deps () {

  sudo timedatectl set-ntp no > /dev/null 2>&1
  apt_install htop curl git build-essential python3 python-is-python3 python3-setuptools pkg-config libtool autoconf automake libpq-dev ntp gawk jq libjemalloc-dev
  node_setup
  pm2 install pm2-logrotate > /dev/null 2>&1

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
  sudo ufw allow ${api_port}/tcp > /dev/null 2>&1
  sudo ufw --force enable > /dev/null 2>&1
  sudo sed -i "/^PermitRootLogin/c PermitRootLogin prohibit-password" /etc/ssh/sshd_config > /dev/null 2>&1
  sudo systemctl restart sshd.service > /dev/null 2>&1

}

install_db () {

  apt_install postgresql postgresql-contrib
  sudo -u postgres psql -c "CREATE USER $USER WITH PASSWORD 'password' CREATEDB;" > /dev/null 2>&1
  dropdb ${name}_$network > /dev/null 2>&1
  createdb ${name}_$network > /dev/null 2>&1

}

install_core () {

  if [ -d $HOME/.config ]; then
    sudo chown -R $USER:$USER $HOME/.config > /dev/null 2>&1
  else
    mkdir $HOME/.config > /dev/null 2>&1
  fi

  yarn global add $repo/$package > /dev/null 2>&1

  mkdir $data > /dev/null 2>&1
  cp -rf "$core/core/bin/config/$network" "$data" > /dev/null 2>&1

  setefile

  echo 'export PATH=$(yarn global bin):$PATH' >> $HOME/.bashrc

}

update () {

  yarn global remove $repo/core > /dev/null 2>&1
  yarn global add $repo/$package > /dev/null 2>&1 || return 1

  [ "$(jq -r '.version' "$core/core/package.json" 2>/dev/null)" = "$npmver" ]

}

remove () {

  pm2 delete ${name}-forger > /dev/null 2>&1
  pm2 delete ${name}-relay > /dev/null 2>&1
  pm2 save > /dev/null 2>&1
  yarn global remove $repo/core > /dev/null 2>&1
  rm -rf $data > /dev/null 2>&1
  rm -rf $HOME/.cache/${name}-core > /dev/null 2>&1
  rm -rf $HOME/.local/share/${name}-core > /dev/null 2>&1
  rm -rf $HOME/.local/state/${name}-core > /dev/null 2>&1
  rm -rf /tmp/$USER/${name}-core > /dev/null 2>&1
  dropdb ${name}_$network > /dev/null 2>&1
  sudo ufw delete allow $p2p_port/tcp > /dev/null 2>&1
  sudo ufw delete allow $api_port/tcp > /dev/null 2>&1

}

config_reset () {

  stop all > /dev/null 2>&1
  rm -rf $config > /dev/null 2>&1
  cp -rf "$core/core/bin/config/$network" "$data" > /dev/null 2>&1
  setefile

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

logs () {

  if [ "$1" = "all" ]; then
    pm2 logs
  else
    pm2 logs ${name}-$1
  fi

}

secret_clear () {

  jq '.secrets = []' $config/delegates.json > delegates.tmp
  mv delegates.tmp $config/delegates.json

}

secret_set () {

  # Delegate secret (12 or 24 words), handed to jq on stdin so it never shows
  # in the process list.
  if [[ $# -ne 12 && $# -ne 24 ]]; then
    echo -e "\n${red}The delegate secret must be 12 or 24 words.${nc}\n"
    exit 1
  fi

  printf '%s' "$*" | jq --rawfile scrt /dev/stdin '.secrets = [$scrt]' $config/delegates.json > delegates.tmp &&
  mv delegates.tmp $config/delegates.json

}

secret_read () {

  # 'secret set -': the secret from stdin, words split on any whitespace.
  # Read by the shell itself (no command line to see); hidden when typed.
  if [ -t 0 ]; then
    read -r -s -a words -p "Delegate secret: "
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

rollback () {

  local fstatus=$(pm2status "${name}-forger" | awk '{print $4}')
  local rstatus=$(pm2status "${name}-relay" | awk '{print $4}')

  stop all > /dev/null 2>&1

  $core/core/bin/run snapshot:rollback --height $1 --network $network --token $name

  if [ "$rstatus" = "online" ]; then
    start relay > /dev/null 2>&1
  fi

  if [ "$fstatus" = "online" ]; then
    start forger > /dev/null 2>&1
  fi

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

  if [ -d $core ]; then

    npm_check

    echo -e -n "${cyan}${name}-core${nc} v${cyan}${corever}${nc} remote: v${cyan}${npmver}${nc} status: "

    if [ "$up2date" = "yes" ]; then
      echo -e "${green}current${nc}\n"
    else
      echo -e "${red}stale${nc}\n"
    fi

  fi

}

db_clear () {

  local fstatus=$(pm2status "${name}-forger" | awk '{print $4}')
  local rstatus=$(pm2status "${name}-relay" | awk '{print $4}')

  stop all > /dev/null 2>&1

  dropdb ${name}_$network > /dev/null 2>&1
  createdb ${name}_$network > /dev/null 2>&1

  if [ "$rstatus" = "online" ]; then
    start relay > /dev/null 2>&1
  fi

  if [ "$fstatus" = "online" ]; then
    start forger > /dev/null 2>&1
  fi

}
