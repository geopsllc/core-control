#!/bin/bash

i=1
sp="/-\|"

red='\033[0;31m'
green='\033[0;32m'
yellow='\033[0;33m'
magenta='\033[0;35m'
cyan='\033[0;36m'
nc='\033[0m'

# pnpm, and the mainsail and pm2 it installs, live in ~/.pnpm
export PNPM_HOME="$HOME/.pnpm"
if [[ ":$PATH:" != *":$PNPM_HOME/bin:"* ]]; then
  export PATH="$PATH:$PNPM_HOME/bin"
fi

als="$(cat $HOME/.bashrc | grep ccontrol)"
ccc="$(cat $HOME/.bashrc | grep cccomp)"

if [ -z "$als" ]; then
  echo "alias ccontrol=$PWD/ccontrol.sh" >> $HOME/.bashrc
fi

if [ -z "$ccc" ]; then
  echo "source $PWD/cccomp.bash" >> $HOME/.bashrc
fi
