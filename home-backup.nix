# Encrypted, versioned backup of the laptop's home folder to the desktop (deneb), with restic.
# `backup-home` runs one now; `backup-restic snapshots` (or restore, mount, ...) talks to the repo.
# The repo password is in pass as backup/restic. Keep a copy in Bitwarden too: a restore
# onto a new laptop starts without the GPG key that opens pass.
{ config, pkgs, lib, machine, ... }:

let
  home = config.home.homeDirectory;

  # Later lines win; "!" brings something back
  excludes = pkgs.writeText "restic-excludes" ''
    # Rebuildable
    node_modules
    .next
    .turbo
    .direnv
    .venv
    __pycache__
    DerivedData
    ${home}/.cache
    ${home}/.npm
    ${home}/.cargo/registry
    ${home}/.cargo/git
    ${home}/.Trash
    ${home}/Applications
    .DS_Store

    # Docker images, containers and volumes
    ${home}/OrbStack
    ${home}/.orbstack

    # From Library, only app data, fonts and preferences
    ${home}/Library/*
    !${home}/Library/Application Support
    !${home}/Library/Fonts
    !${home}/Library/Preferences

    # macOS guards these, or can recreate them
    ${home}/Library/Application Support/com.apple.*
    ${home}/Library/Application Support/AddressBook
    ${home}/Library/Application Support/CallHistory*
    ${home}/Library/Application Support/CloudDocs
    ${home}/Library/Application Support/FaceTime
    ${home}/Library/Application Support/FileProvider
    ${home}/Library/Application Support/Knowledge
    ${home}/Library/Preferences/com.apple.*

    # Big and re-downloadable
    ${home}/Library/Application Support/Steam/steamapps/common
    ${home}/Library/Application Support/Steam/Steam.AppBundle
    ${home}/.local/share/claude/versions
    ${home}/.local/share/pnpm
    ${home}/.local/share/yarn
    ${home}/Library/Application Support/Syncthing
    ${home}/Library/Application Support/**/Cache
    ${home}/Library/Application Support/**/Code Cache
    ${home}/Library/Application Support/**/GPUCache
    ${home}/Library/Application Support/**/CacheStorage
  '';

  env = ''
    export PATH="${lib.makeBinPath [ pkgs.restic config.programs.password-store.package config.programs.gpg.package pkgs.coreutils ]}:/usr/bin:/bin"
    export RESTIC_REPOSITORY="''${RESTIC_REPOSITORY:-sftp:deneb:Backup/restic-laptop}"
    export RESTIC_PASSWORD_COMMAND="''${RESTIC_PASSWORD_COMMAND:-pass show backup/restic}"
    # nixpkgs' restic puts its own ssh first in PATH, and that one rejects UseKeychain
    restic() {
      command restic -o sftp.command="/usr/bin/ssh -o BatchMode=yes -o ServerAliveInterval=60 deneb -s sftp" "$@"
    }
  '';

  backup-restic = pkgs.writeShellScriptBin "backup-restic" ''
    ${env}
    restic "$@"
  '';

  backup-home = pkgs.writeShellScriptBin "backup-home" ''
    ${env}
    state="$HOME/.local/state/backup-home"
    mkdir -p "$state"
    age() { echo $(( $(date +%s) - $(stat -c %Y "$state/$1" 2>/dev/null || echo 0) )); }

    # launchd calls this hourly with --if-due, so a day when either machine is asleep
    # gets picked up at the next chance
    if [ "$1" = --if-due ]; then
      [ "$(age last-success)" -lt 72000 ] && exit 0
      if ! ssh -o BatchMode=yes -o ConnectTimeout=10 deneb true; then
        echo "$(date) deneb unreachable"
        problem="the desktop has been unreachable"
      fi
    fi

    if [ -z "$problem" ]; then
      echo "$(date) starting"
      # deneb suspends after an hour idle, and ssh traffic doesn't count. Hold that off until
      # this connection closes. (Has to be a user unit: plain ssh isn't allowed to inhibit.)
      sleep infinity | ssh -o BatchMode=yes -o ServerAliveInterval=60 deneb \
        systemd-run --user --pipe --quiet --collect -p RuntimeMaxSec=1d \
        systemd-inhibit --what=sleep --who=backup-home --why=Backup cat &
      trap 'pkill -P $$' EXIT
      # Clear locks left by a run that was cut off; ones still in use are kept
      restic unlock
      # Exit 3 means it saved a snapshot but couldn't read some files
      caffeinate -i -w $$ &  # keep the Mac awake until this script ends
      restic backup "$HOME" --one-file-system --exclude-caches \
        --exclude-file ${excludes} --retry-lock 10m
      rc=$?
      if [ $rc = 0 ] || [ $rc = 3 ]; then
        touch "$state/last-success"
        restic forget --group-by host --keep-daily 14 --keep-weekly 8 --keep-monthly 12 \
          --keep-yearly 3 --prune --retry-lock 10m
        echo "$(date) done ($rc)"
        exit 0
      fi
      problem="restic failed ($rc)"
      echo "$(date) $problem"
    fi

    # Quiet about one missed day; speak up, at most daily, after three
    if [ "$(age last-success)" -gt 259200 ] && [ "$(age last-warning)" -gt 86400 ]; then
      touch "$state/last-warning"
      osascript -e "display notification \"No backup in over 3 days: $problem. See ~/Library/Logs/backup-home.log\" with title \"Laptop backup\""
    fi
    exit 1
  '';
in
lib.mkIf machine.isPersonal {
  home.packages = [ backup-home backup-restic ];

  launchd.agents.backup-home = {
    enable = true;
    config = {
      ProgramArguments = [ "${backup-home}/bin/backup-home" "--if-due" ];
      StartInterval = 3600;
      ProcessType = "Background";
      StandardOutPath = "${home}/Library/Logs/backup-home.log";
      StandardErrorPath = "${home}/Library/Logs/backup-home.log";
    };
  };
}
