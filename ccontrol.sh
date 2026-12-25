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

    if [[ -d $data || -d $core ]]; then
      echo -e "\n${red}Core already installed. Please remove first.${nc}\n"
      exit 1
    fi

    sysinfo
    sudo -v
    apt_get update > /dev/null 2>&1

    install_deps & spin "Installing Dependencies"
    secure & spin "Securing System"
    install_db & spin "Installing Database"
    install_core & spin "Setting up Core" "\n"

  elif [[ ( "$1" = "update" ) && ( "$2" = "core" ) && ( -z "$3" ) ]]; then

    if [[ ! -d $data || ! -d $core ]]; then
      echo -e "\n${red}Core not installed. Please install first.${nc}\n"
      exit 1
    fi

    cd $core > /dev/null 2>&1
    git_check

    if [ "$(node_major)" != "$node_version" ]; then
      node_changed="yes"
    fi

    # A Node.js switch rebuilds Core even if its source is current: the native
    # modules are built for the Node.js they were installed with. So does an
    # earlier update that didn't finish ($pending): its source may be current
    # already, but the build isn't.
    local pending="$core/.git/ccontrol-update-pending"

    if [[ "$up2date" = "yes" && "$node_changed" != "yes" && ! -f "$pending" ]]; then
      echo -e "Already up-to-date."
      exit 1
    fi

    # Root only to switch Node.js (n and the global npm tools live in /usr/local);
    # the Core update itself needs none. Checked before anything changes.
    if [ "$node_changed" = "yes" ]; then
      need_sudo "Updating Node.js to v$node_version" "update core"
    fi

    sysinfo
    touch "$pending"

    if [ "$node_changed" = "yes" ]; then
      if ! { node_setup & spin "Updating Node.js to v$node_version"; }; then
        echo -e "${red}Core was not changed. Check 'node -v' and 'which -a node', then try again.${nc}\n"
        exit 1
      fi
    fi

    git pull > /dev/null 2>&1

    if [ "$?" != "0" ]; then
      rm yarn.lock > /dev/null 2>&1
      git pull > /dev/null 2>&1
    fi

    if [ "$?" != "0" ]; then
      echo -e "\n${red}git pull failed - check for conflicts${nc}\n"
      exit 1
    fi

    if ! { update & spin "Updating Core" "\n"; }; then
      echo -e "${red}The build failed: don't restart Core. Run '${cyan}ccontrol update core${red}' again to retry.${nc}\n"
      exit 1
    fi

    rm -f "$pending"

    # Never restarted here: the restart is timed by hand so the forger doesn't miss a block.
    if [ "$node_changed" = "yes" ]; then
      echo -e "${red}Core updated and Node.js switched to v$node_version. When ready, run '${cyan}ccontrol restart${red}' to load both.${nc}\n"
    else
      echo -e "${red}Core updated. When ready, run '${cyan}ccontrol restart${red}' to load it.${nc}\n"
    fi

  elif [[ ( "$1" = "remove" ) && ( "$2" = "core" || -z "$2" ) && ( -z "$3" ) ]]; then

    if [[ ! -d $data && ! -d $core ]]; then
      echo -e "\n${red}Core not installed.${nc}\n"
      exit 1
    fi

    sysinfo
    sudo -v
    remove & spin "Removing Core" "\n"

  elif [[ ( "$1" = "config" ) && ( "$2" = "reset"  ) && ( -z "$3" ) ]]; then

    if [[ ! -d $data || ! -d $core ]]; then
      echo -e "\n${red}Core not installed. Please install first.${nc}\n"
      exit 1
    fi

    config_reset &

    sleep 1
    echo -e "\n${cyan}Processes Stopped...${nc}"
    sleep 1
    echo -e "${cyan}Configs Replaced with Defaults...${nc}"
    echo -e "${green}All Done!${nc}\n"

  elif [[ ( "$1" = "start" ) && ( "$2" = "relay" || "$2" = "forger" || "$2" = "all" || -z "$2" ) && ( -z "$3" ) ]]; then

    if [[ ! -d $data || ! -d $core ]]; then
      echo -e "\n${red}Core not installed. Please install first.${nc}\n"
      exit 1
    fi

    if [ -z "$2" ]; then
      set -- "$1" "all"
    fi

    start $2

    echo -e "\n${green}All Done!${nc}\n"

  elif [[ ( "$1" = "restart" ) && ( "$2" = "relay" || "$2" = "forger" || "$2" = "all" || -z "$2" ) && ( -z "$3" ) ]]; then

    if [[ ! -d $data || ! -d $core ]]; then
      echo -e "\n${red}Core not installed. Please install first.${nc}\n"
      exit 1
    fi

    if [ -z "$2" ]; then
      set -- "$1" "all"
    fi

    restart $2

    echo -e "\n${green}All Done!${nc}\n"

  elif [[ ( "$1" = "restart" ) && ( "$2" = "safe" ) && ( "$3" = "dry" || -z "$3" ) && ( -z "$4" ) ]]; then

    if [[ ! -d $data || ! -d $core ]]; then
      echo -e "\n${red}Core not installed. Please install first.${nc}\n"
      exit 1
    fi

    if [ "$3" = "dry" ]; then
      slots plan || exit 1
    else
      restart_safe || exit 1
    fi

  elif [[ ( "$1" = "stop" ) && ( "$2" = "relay" || "$2" = "forger" || "$2" = "all" || -z "$2" ) && ( -z "$3" ) ]]; then

    if [[ ! -d $data || ! -d $core ]]; then
      echo -e "\n${red}Core not installed. Please install first.${nc}\n"
      exit 1
    fi

    if [ -z "$2" ]; then
      set -- "$1" "all"
    fi

    stop $2

    echo -e "\n${green}All Done!${nc}\n"

  elif [[ ( "$1" = "status" ) && ( "$2" = "relay" || "$2" = "forger" || "$2" = "all" || -z "$2" ) && ( -z "$3" ) ]]; then

    if [[ ! -d $data || ! -d $core ]]; then
      echo -e "\n${red}Core not installed. Please install first.${nc}\n"
      exit 1
    fi

    if [ -z "$2" ]; then
      set -- "$1" "all"
    fi

    status $2

  elif [[ ( "$1" = "system" ) && ( "$2" = "info" || -z "$2" ) && ( -z "$3" ) ]]; then

    sysinfo

  elif [[ ( "$1" = "system" ) && ( "$2" = "update" ) && ( -z "$3" || "$3" = "force" ) && ( -z "$4" ) ]]; then

    sysinfo
    sudo -v
    sysupdate $3

  elif [[ ( "$1" = "logs" ) && ( "$2" = "relay" || "$2" = "forger" || "$2" = "all" || -z "$2" ) && ( -z "$3" ) ]]; then

    if [ -z "$2" ]; then
      set -- "$1" "all"
    fi

    logs $2

  elif [[ ( "$1" = "secret" ) && ( ( "$2" = "set" && "$3" = "-" && -z "$4" ) || ( "$2" = "set" && ! -z "${14}" && -z "${15}" ) || ( "$2" = "set" && ! -z "${26}" && -z "${27}" ) || ( "$2" = "clear" && -z "$3" ) ) ]]; then

    if [[ ! -d $data || ! -d $core ]]; then
      echo -e "\n${red}Core not installed. Please install first.${nc}\n"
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

    echo -e "\n${green}All Done!${nc}\n"

  elif [[ ( "$1" = "update" ) && ( "$2" = "self" ) && ( -z "$3" ) ]]; then

    git pull

  elif [[ ( "$1" = "remove" ) && ( "$2" = "self" ) && ( -z "$3" ) ]]; then

    selfremove

    echo -e "\n${green}All Done!${nc}\n"

  elif [[ ( "$1" = "update" ) && ( "$2" = "check" || -z "$2" ) && ( -z "$3" ) ]]; then

    update_info

  elif [[ ( "$1" = "rollback" ) && ( ! -z "$2" ) && ( -z "$3" ) ]]; then

    rollback $2

  elif [[ ( "$1" = "database" ) && ( "$2" = "clear" ) && ( -z "$3" ) ]]; then

    db_clear

    echo -e "\n${green}All Done!${nc}\n"

  else

    wrong_arguments

  fi

  trap cleanup SIGINT SIGTERM SIGKILL

}

main "$@"
