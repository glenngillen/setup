{
  config,
  primaryUser,
  pkgs,
  inputs,
  ...
}:
let
  # Zed writes JSONC (trailing commas, comments) to its settings.json, which
  # jq refuses to parse, so merge with a JSON5-tolerant parser instead.
  mergeZedSettings =
    pkgs.writers.writePython3Bin "merge-zed-settings"
      {
        libraries = [ pkgs.python3Packages.json5 ];
      }
      ''
        """Merge Nix-managed Zed settings over Zed's own settings.json.

        Usage: merge-zed-settings <nix.json> <live.json>
        Writes the merged result to stdout; Nix-managed keys win.
        """
        import json
        import pathlib
        import sys

        import json5


        def merge(base, overrides):
            result = dict(base)
            for key, value in overrides.items():
                if isinstance(value, dict) and isinstance(result.get(key), dict):
                    result[key] = merge(result[key], value)
                else:
                    result[key] = value
            return result


        nix = json.loads(pathlib.Path(sys.argv[1]).read_text())
        live = json5.loads(pathlib.Path(sys.argv[2]).read_text())

        json.dump(merge(live, nix), sys.stdout, indent=2)
        sys.stdout.write("\n")
      '';

  # nixpkgs' ruby lives read-only in the store, so a bare `gem install` tries to
  # write into /nix/store and fails. Point GEM_HOME somewhere writable instead,
  # scoped by Ruby version so gems don't collide across upgrades. Bundler and
  # rubygems ship with the interpreter, so nothing needs installing to bootstrap.
  # `version.libDir` is the gem ABI directory ("3.4.0"), which is what rubygems
  # would have appended itself had GEM_HOME been left alone.
  rubyGemHome = "$HOME/.gem/ruby/${pkgs.ruby_3_4.version.libDir}";

  # Bundler is the only thing that has to sit ahead of /run/current-system/sw/bin
  # (to beat the interpreter's mismatched copy), so hoisting the whole of
  # GEM_HOME/bin to achieve it is broader than the problem: that directory then
  # also outranks /opt/homebrew/bin, and *every* binstub in it wins -- including
  # transitive ones nobody asked for. The `tilt` gem arrives as a dependency of
  # sinatra/haml/slim and its binstub shadowed Homebrew's Tilt, the Kubernetes
  # tool, exactly this way. Link Bundler alone into its own directory and hoist
  # that; GEM_HOME/bin then goes on the tail of PATH, so `gem install`ed tools
  # stay reachable without outranking anything.
  rubyBundlerBin = "$HOME/.gem/bundler-bin";

  # `bundle install` writes here rather than into GEM_HOME, so application
  # dependencies never reach a binstub directory at all and are reached via
  # `bundle exec`. Bundler appends its own ruby/<abi>/ underneath, so this needs
  # no version scoping.
  rubyBundlePath = "$HOME/.gem/bundle";

  # Copy-on-write git worktrees with code-anchored notes. Not in nixpkgs, so
  # build the tagged release from source; bump `version` and `hash` to upgrade.
  lane = pkgs.rustPlatform.buildRustPackage rec {
    pname = "lane";
    version = "0.2.0";
    src = pkgs.fetchFromGitHub {
      owner = "lukeed";
      repo = "lane";
      rev = "v${version}";
      hash = "sha256-lQTYZ2vZZ7FWaL3aX5o/fB6WzFlEkorzkpQSJjfn85Y=";
    };
    cargoLock.lockFile = "${src}/Cargo.lock";
    # The workspace also builds lane-tour, which we don't want installed.
    cargoBuildFlags = [ "--package=lane" ];
    # Its tests drive real git repos and reflink clones, which the build
    # sandbox can't provide.
    doCheck = false;
  };
in
{
  nixpkgs.overlays = [
    (
      final: prev:
      let
        pkgsGo = import inputs.nixpkgs-go {
          system = prev.stdenv.hostPlatform.system;
          # Let the pinned nixpkgs use its own defaults; they can differ in type.
          config = config.nixpkgs.config;
        };
      in
      {
        go = pkgsGo.go;
      }
    )
  ];
  environment.systemPackages = with pkgs; [
    nixd
    awscli2
    sops
    opentofu
    ffmpeg
    lane
    ttyd
    vhs
    whisper-cpp
  ];

  environment.shellInit = ''
    switchyubi() {
      rm -r ~/.gnupg/private-keys-v1.d
      gpgconf --kill gpg-agent
      gpg --card-status
      gpgconf --launch gpg-agent
    }
  '';

  homebrew = {
    enable = true;

    onActivation = {
      autoUpdate = false;
      upgrade = true;
    };

    global.brewfile = true;

    # Trusted via extraConfig because nix-darwin's tap submodule has no
    # `trusted` option yet. See the same pattern in home/infracost.nix.
    extraConfig = ''
      tap "glenngillen/tap", trusted: { formulae: "tf" }
    '';

    # homebrew is best for GUI apps
    # nixpkgs is best for CLI tools
    brews = [
      "aws-shell"
      # direnv now comes from home-manager's programs.direnv (with nix-direnv)
      "bandwhich"
      "bat" # cat replacement
      "bottom" # top/htop replacement
      "coreutils"
      "difftastic"
      "docker"
      "docker-compose"
      "dust" # du replacement
      "eza" # ls replacement
      "fd" # find replacement
      "gh"
      "ghi"
      "git-lfs"
      "gpg"
      "gping" # ping replacement
      "heroku"
      "pinentry"
      "pinentry-mac"
      "procs" # ps replacement
      "sqlite"
      "starship"
      "xh" # curl alternative
      "zig"
      "xcodegen"
      "libpq"
      "glenngillen/tap/tf"
    ];

    casks = [
      "1password-cli"
      "ghostty"
      "zed"

      "screenflow"

      "vibetunnel"

      "session-manager-plugin"
    ];

    masApps = {
      "Patterns" = 429449079;
      "Xcode" = 497799835;
    };
  };
  home-manager.users.${primaryUser} =
    { lib, ... }:
    {
      home = {

        packages = [
          pkgs.go
        ];

        shellAliases = {
          # Use the Homebrew macOS CLI, including in shells with an old
          # Home Manager `zed=zeditor` alias still loaded.
          zed = "/opt/homebrew/bin/zed";
          ls = "eza -Ahl --git";
          cat = "bat";
          grep = "rg";
          find = "fd";
          du = "dust";
          ps = "procs";
          top = "btop";
          htop = "btop";
          ping = "gping";

          cd = "z";

          # git
          gpull = "git pull";
          gpush = "git push";
          gfpush = "git push --force-with-lease";
          gpr = "git pull --rebase";
          gdiff = "git diff";
          gcom = "git commit";
          gca = "git commit -a";
          gcam = "git commit -am";
          gco = "git checkout";
          gbr = "git branch";
          gst = "git status";
          grm = "git status | grep deleted | awk '{print \$3}' | xargs git rm";
          gphm = "git push heroku master";
          gpsm = "git push staging master";
          gadd = "git add";

          # heroku
          hk = "heroku";

          # commands starting with % for pasting from web
          "%" = " ";

        };

        sessionVariables = {
          EDITOR = "zed --wait";
          GEM_HOME = rubyGemHome;
          BUNDLE_PATH = rubyBundlePath;
        };

        sessionPath = [ rubyBundlerBin ];

        # sessionPath only ever prepends, and GEM_HOME/bin specifically must not
        # outrank Homebrew (see rubyBundlerBin), so append it by hand. This lands
        # in hm-session-vars.sh alongside sessionPath, which both login and
        # non-login shells source -- putting it in zsh's initContent would limit
        # it to interactive shells.
        sessionVariablesExtra = ''
          export PATH="$PATH:${rubyGemHome}/bin"
        '';

        file.".config/fzf-git.sh".source = ./configs/fzf-git.sh;
        file."/Library/Application\ Support/com.mitchellh.ghostty/config".source = ./configs/ghostty.config;
      };

      # nixpkgs replaces the interpreter's bundled RubyGems with its own (see
      # `postUnpack` in pkgs/development/interpreters/ruby) but leaves Ruby's
      # Bundler in place, so the two arrive mismatched. A Bundler older than its
      # RubyGems re-defines Gem::Platform constants that RubyGems already
      # defines, and every `bundle` invocation prints a wall of "already
      # initialized constant" warnings.
      #
      # RubyGems 3.x and Bundler 2.x are released together and their minors move
      # in lockstep, so derive the wanted Bundler from whichever RubyGems we
      # ended up with rather than hardcoding it -- otherwise the next nixpkgs
      # RubyGems bump silently reintroduces the mismatch. rubyBundlerBin precedes
      # the store copy on PATH, so this shadows the bundled one.
      home.activation.matchBundlerToRubygems = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        export PATH="${lib.makeBinPath [ pkgs.ruby_3_4 ]}:$PATH"
        export GEM_HOME="${rubyGemHome}"

        rubygems_minor="$(gem --version | cut -d. -f2)"
        want="~> 2.''${rubygems_minor}"

        if ! gem list -i bundler -v "$want" >/dev/null 2>&1; then
          $DRY_RUN_CMD gem install bundler -v "$want" --no-document
        fi

        # The only binstubs hoisted above Homebrew. Rebuilt from scratch every
        # activation so a Bundler upgrade cannot strand a dangling link and
        # nothing else can accumulate in here.
        $DRY_RUN_CMD rm -rf "${rubyBundlerBin}"
        $DRY_RUN_CMD mkdir -p "${rubyBundlerBin}"
        for stub in bundle bundler; do
          $DRY_RUN_CMD ln -s "${rubyGemHome}/bin/$stub" "${rubyBundlerBin}/$stub"
        done
      '';

      home.activation.zedSettings = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
        settings_dir="$HOME/.config/zed"
        settings_file="$settings_dir/settings.json"
        settings_tmp="$settings_dir/.settings.json.tmp"

        mkdir -p "$settings_dir"
        if [ -f "$settings_file" ] && [ ! -L "$settings_file" ]; then
          # Preserve settings written by Zed while keeping Nix-managed values
          # authoritative when the same key exists in both files.
          ${mergeZedSettings}/bin/merge-zed-settings \
            ${./configs/zed-settings.json} "$settings_file" > "$settings_tmp"
        else
          cp ${./configs/zed-settings.json} "$settings_tmp"
        fi
        rm -f "$settings_file"
        install -m 0644 "$settings_tmp" "$settings_file"
        rm -f "$settings_tmp"
      '';

      programs = {
        zsh = {
          enable = true;
          initContent = ''
            export PATH="/opt/homebrew/opt/zig@0.15/bin:/opt/homebrew/opt/libpq/bin:$PATH"
            # zoxide is already initialised by programs.zoxide.enableZshIntegration
            # (shell.nix), near the top of .zshrc. Re-running it here was a no-op at
            # best and, in shells where the bare `zoxide` isn't on PATH, printed
            # "command not found: zoxide" on every startup.
            source ~/.config/fzf-git.sh
            # lets `lane new`/`lane enter` cd into the lane, and completes lane names
            eval "$(${lane}/bin/lane shellenv)"
          '';
          shellAliases = {
            reload = ". ~/.zshenv && . ~/.zshrc";
          };
        };
        go.enable = true;
        ripgrep = {
          enable = true;
        };

      };
    };
  programs = {
    gnupg.agent = {
      enable = true;
    };
    zsh = {
      enable = true;
      enableBashCompletion = true;
      enableCompletion = true;
      enableFzfCompletion = true;
      enableFzfGit = true;
      enableFzfHistory = true;
    };

  };
}
