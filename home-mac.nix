{ config, pkgs, lib, machine, ... }:

{
  home.homeDirectory = "/Users/dustinswan";

  home.packages = with pkgs; [
    iina
    moonlight-qt
  ];

  home.sessionPath = [ "/opt/homebrew/bin" ];
  home.sessionVariables.BROWSER = "open";

  programs.man.generateCaches = false;

  programs.ghostty.package = pkgs.ghostty-bin;
  programs.ghostty.settings.font-size = 16;

  # Remember SSH key passphrases in the macOS Keychain
  programs.ssh.settings."*".UseKeychain = "yes";

  # GUI apps that can't come from nix. `update` installs anything missing;
  # `brew bundle cleanup --global` lists strays. Work mac manages its casks by hand.
  xdg.configFile."homebrew/Brewfile" = lib.mkIf machine.isPersonal {
    text = ''
      cask "beeper"
      cask "brave-browser"
      cask "electrum"
      cask "karabiner-elements"
      cask "orbstack"
      cask "raycast"
      cask "steam"
      cask "tailscale-app"
    '';
  };

  # Read-only on purpose: edit here, not in the Karabiner GUI
  xdg.configFile."karabiner/karabiner.json".text = builtins.toJSON {
    global.show_in_menu_bar = false;
    profiles = [{
      name = "Default";
      selected = true;
      virtual_hid_keyboard.keyboard_type_v2 = "ansi";
      complex_modifications.rules = [{
        description = "Caps Lock: Escape when tapped, Control when held";
        manipulators = [{
          type = "basic";
          from = { key_code = "caps_lock"; modifiers.optional = [ "any" ]; };
          to = [{ key_code = "left_control"; }];
          to_if_alone = [{ key_code = "escape"; }];
        }];
      } {
        # Easier on the right wrist than reaching for Enter. Other modifiers pass
        # through (Ctrl-Shift-M = Shift-Enter). key_code is physical; M is the same in Dvorak.
        description = "Ctrl-M: Enter";
        manipulators = [{
          type = "basic";
          from = { key_code = "m"; modifiers = { mandatory = [ "control" ]; optional = [ "any" ]; }; };
          to = [{ key_code = "return_or_enter"; }];
        }];
      }];
    }];
  };

  # services.gpg-agent's launchd socket crash-loops on macOS; gpg starts its own agent
  home.file.".gnupg/gpg-agent.conf".text = ''
    pinentry-program ${pkgs.pinentry_mac}/bin/pinentry-mac
    default-cache-ttl 34560000
    max-cache-ttl 34560000
  '';

  launchd.agents.mbsync = {
    enable = machine.isPersonal;
    config = {
      ProgramArguments = [ "${pkgs.isync}/bin/mbsync" "-a" ];
      StartInterval = 900;  # every 15 minutes
      StandardOutPath = "/tmp/mbsync.log";
      StandardErrorPath = "/tmp/mbsync.err";
      EnvironmentVariables = {
        PATH = "${config.programs.password-store.package}/bin:${config.programs.gpg.package}/bin:/usr/bin:/bin";
      };
    };
  };

  launchd.agents.vdirsyncer = {
    enable = machine.isPersonal;
    config = {
      ProgramArguments = [ "${pkgs.vdirsyncer}/bin/vdirsyncer" "sync" ];
      StartInterval = 900;  # every 15 minutes
      StandardOutPath = "/tmp/vdirsyncer.log";
      StandardErrorPath = "/tmp/vdirsyncer.err";
      EnvironmentVariables = {
        PATH = "${config.programs.password-store.package}/bin:${config.programs.gpg.package}/bin:/usr/bin:/bin";
      };
    };
  };

  # The Nix installer only hooks bash/zsh; this is what puts nix on fish's PATH
  programs.fish.shellInit = ''
    source /nix/var/nix/profiles/default/etc/profile.d/nix-daemon.fish
  '';

  imports = [
    ./home-backup.nix
    ./home-cli.nix
    ./home-gui.nix
    ./home-majorrocket.nix
    ./home-mail.nix
    ./home-sync.nix
  ];
}
