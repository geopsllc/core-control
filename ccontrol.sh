#!/bin/bash

basedir="$(dirname "$(cat $HOME/.bashrc | grep ccontrol | awk -F"=" '{print $2}')")"
execdir="$(dirname "$0")"

if [[ "$basedir" != "." && "$execdir" != "." ]]; then
  cd $basedir
elif [[ "$basedir" = "." && "$execdir" != "." ]]; then
  cd $PWD/$execdir
fi

basedir="$PWD"

. "project.conf"
. "functions.sh"
. "misc.sh"

main () {

  if [[ ( "$1" = "install" ) && ( "$2" = "core" || -z "$2" ) && ( -z "$3" ) ]]; then

    if [[ -d $data ]] || command -v mainsail > /dev/null 2>&1; then
      echo -e "\n${red}Mainsail already installed. Please remove first.${nc}\n"
      exit 1
    fi

    local os_id=$(. /etc/os-release && echo "$ID")
    local os_ver=$(. /etc/os-release && echo "${VERSION_ID%%.*}")

    if [[ "$os_id" != "ubuntu" || "$os_ver" -lt 22 ]]; then
      echo -e "\n${red}Mainsail needs Ubuntu 22.04 or newer.${nc}\n"
      exit 1
    fi

    sysinfo
    sudo -v
    apt_get update > /dev/null 2>&1

    install_deps & spin "Installing Dependencies" || exit 1
    secure & spin "Securing System"
    install_core & spin "Setting up Mainsail" "\n" || exit 1

    echo -e "${cyan}For a validator, set its BIP39 mnemonic with '${nc}ccontrol secret set${cyan}'. Then run '${nc}ccontrol start${cyan}'.${nc}"
    echo -e "${cyan}Log out and back in to get the ccontrol, mainsail and pm2 commands in your shell.${nc}\n"

  elif [[ ( "$1" = "update" ) && ( "$2" = "core" ) && ( -z "$3" ) ]]; then

    # Left by an update that didn't finish: Mainsail may be gone.
    local pending="$data/.ccontrol-update-pending"

    if ! installed && [ ! -f "$pending" ]; then
      echo -e "\n${red}Mainsail not installed. Please install first.${nc}\n"
      exit 1
    fi

    npm_check

    if [ "$(node_major)" != "$node_version" ]; then
      node_changed="yes"
    fi

    if [[ "$up2date" = "yes" && "$node_changed" != "yes" && ! -f "$pending" ]]; then
      echo -e "Already up-to-date."
      exit 1
    fi

    # Root only to switch Node.js (n installs it in /usr/local); Mainsail, pnpm
    # and pm2 live in ~/.pnpm, so an update without a Node.js change needs none.
    if [ "$node_changed" = "yes" ]; then
      need_sudo "Updating Node.js to v$node_version" "update core"
    fi

    sysinfo

    if [ "$node_changed" = "yes" ]; then
      node_setup & spin "Updating Node.js to v$node_version" || exit 1
    fi

    touch "$pending"

    if ! { update & spin "Updating Mainsail" "\n"; }; then
      echo -e "${red}The install failed: don't restart Mainsail. Run '${cyan}ccontrol update core${red}' again to retry.${nc}\n"
      exit 1
    fi

    rm -f "$pending"
    restart_updated || exit 1

  elif [[ ( "$1" = "remove" ) && ( "$2" = "core" || -z "$2" ) && ( -z "$3" ) ]]; then

    if [[ ! -d $data ]] && ! command -v mainsail > /dev/null 2>&1; then
      echo -e "\n${red}Mainsail not installed.${nc}\n"
      exit 1
    fi

    sysinfo
    sudo -v
    remove & spin "Removing Mainsail" "\n"

  elif [[ ( "$1" = "config" ) && ( "$2" = "reset"  ) && ( -z "$3" ) ]]; then

    if ! installed; then
      echo -e "\n${red}Mainsail not installed. Please install first.${nc}\n"
      exit 1
    fi

    echo
    config_reset & spin "Stopping Mainsail and replacing configs with defaults" "\n" || exit 1
    echo -e "${red}Set your validator mnemonic again if this node is a validator.${nc}\n"

  elif [[ ( "$1" = "start" || "$1" = "restart" || "$1" = "stop" || "$1" = "status" ) && ( -z "$2" ) ]]; then

    if ! installed; then
      echo -e "\n${red}Mainsail not installed. Please install first.${nc}\n"
      exit 1
    fi

    $1

    if [ "$1" != "status" ]; then
      echo -e "\n${green}All Done!${nc}\n"
    fi

  elif [[ ( "$1" = "restart" ) && ( "$2" = "safe" ) && ( "$3" = "dry" || -z "$3" ) && ( -z "$4" ) ]]; then

    if ! installed; then
      echo -e "\n${red}Mainsail not installed. Please install first.${nc}\n"
      exit 1
    fi

    if [ "$3" = "dry" ]; then
      slots plan || exit 1
    else
      restart_safe || exit 1
    fi

  elif [[ ( "$1" = "system" ) && ( "$2" = "info" || -z "$2" ) && ( -z "$3" ) ]]; then

    sysinfo

  elif [[ ( "$1" = "system" ) && ( "$2" = "update" ) && ( -z "$3" || "$3" = "force" ) && ( -z "$4" ) ]]; then

    sysinfo
    sudo -v
    sysupdate $3

  elif [[ ( "$1" = "logs" ) && ( -z "$2" ) ]]; then

    logs

  elif [[ ( "$1" = "secret" ) && ( ( "$2" = "set" && "$3" = "-" && -z "$4" ) || ( "$2" = "set" && ! -z "${14}" && -z "${15}" ) || ( "$2" = "set" && ! -z "${26}" && -z "${27}" ) || ( "$2" = "clear" && -z "$3" ) ) ]]; then

    if ! installed; then
      echo -e "\n${red}Mainsail not installed. Please install first.${nc}\n"
      exit 1
    fi

    if [[ "$2" = "set" && "$3" = "-" ]]; then
      secret_read
      secret_set "${words[@]}"
    elif [ "$2" = "set" ]; then
      shift 2
      secret_set "$@"
    else
      secret_clear
    fi

    if online; then
      pm2 restart $name > /dev/null 2>&1
      echo -e "\n${green}All Done! Mainsail restarted with the new secret.${nc}\n"
    else
      echo -e "\n${green}All Done!${nc}\n"
    fi

  elif [[ ( "$1" = "update" ) && ( "$2" = "self" ) && ( -z "$3" ) ]]; then

    git pull

  elif [[ ( "$1" = "remove" ) && ( "$2" = "self" ) && ( -z "$3" ) ]]; then

    selfremove

    echo -e "\n${green}All Done!${nc}\n"

  elif [[ ( "$1" = "update" ) && ( "$2" = "check" || -z "$2" ) && ( -z "$3" ) ]]; then

    update_info

  elif [[ ( "$1" = "database" ) && ( "$2" = "clear" ) && ( -z "$3" ) ]]; then

    if ! installed; then
      echo -e "\n${red}Mainsail not installed. Please install first.${nc}\n"
      exit 1
    fi

    db_clear

    echo -e "\n${green}All Done!${nc}\n"

  else

    wrong_arguments

  fi

}

main "$@"
