{
  description = "Raring: Garmin Connect IQ watch app and optional face";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/c59305bab2065cfecc4944690d9eedbb56f3a9fa";
    # Connect IQ's Linux simulator links WebKitGTK 4.0 and libsoup 2.4.
    nixpkgs-ciq.url = "github:nixos/nixpkgs/50ab793786d9de88ee30ec4e4c24fb4236fc2674";
  };

  outputs = {nixpkgs, nixpkgs-ciq, ...}: let
    system = "x86_64-linux";
    pkgs = import nixpkgs { inherit system; };

    # Garmin Connect IQ SDK for the watch apps (`nix develop .#watch`). Its
    # binaries run unpatched inside an FHS environment; device files come
    # from Garmin's SDK manager into ~/.Garmin/ConnectIQ/Devices.
    ciqPkgs = import nixpkgs-ciq {
      inherit system;
      config.allowUnfree = true;
    };
    ciqSdk = ciqPkgs.stdenvNoCC.mkDerivation rec {
      pname = "connectiq-sdk";
      version = "9.3.0";
      src = ciqPkgs.fetchurl {
        url = "https://developer.garmin.com/downloads/connect-iq/sdks/connectiq-sdk-lin-${version}-2026-10-20-95888f262.zip";
        hash = "sha256-FlPMmO3XAClnCj4/zUrW50aXSot1intzak4RUG39i8g=";
      };
      nativeBuildInputs = [ciqPkgs.unzip];
      dontUnpack = true;
      dontFixup = true;
      installPhase = ''
        mkdir -p $out
        unzip -q $src -d $out
      '';
    };
    # Downloads device files after a Garmin sign-in. Garmin serves it from an
    # unversioned URL, so this hash changes when they update it.
    ciqSdkManager = ciqPkgs.stdenvNoCC.mkDerivation {
      pname = "connectiq-sdk-manager";
      version = "1.0.16";
      src = ciqPkgs.fetchurl {
        url = "https://developer.garmin.com/downloads/connect-iq/sdk-manager/connectiq-sdk-manager-linux.zip";
        sha256 = "0293617cf5b4ff4a326addabd6b0e5ea32154163b8e115fdd45ee54dab9cf611";
      };
      nativeBuildInputs = [ciqPkgs.unzip];
      dontUnpack = true;
      dontFixup = true;
      installPhase = ''
        mkdir -p $out
        unzip -q $src -d $out
      '';
    };
    ciqFhs = ciqPkgs.buildFHSEnv {
      name = "ciq-fhs";
      targetPkgs = p:
        with p; [
          jdk17
          glib
          glib-networking
          gtk3
          atk
          cairo
          pango
          gdk-pixbuf
          webkitgtk_4_0
          libsoup
          libjpeg8
          libpng
          zlib
          expat
          # The simulator exports its own partial FreeType, including
          # TT_New_Context; bind FreeType's internal calls to its own code.
          (freetype.overrideAttrs (o: {
            NIX_LDFLAGS = "${o.NIX_LDFLAGS or ""} -Bsymbolic";
          }))
          fontconfig
          dejavu_fonts
          libsecret
          curl
          # WebKit's web process needs EGL even when nothing is composited.
          libglvnd
          mesa.drivers
          libusb1
          udev
          libxkbcommon
          xorg.libX11
          xorg.libXext
          xorg.libXxf86vm
          xorg.libSM
          stdenv.cc.cc.lib
        ];
      profile = ''
        export __EGL_VENDOR_LIBRARY_FILENAMES=${ciqPkgs.mesa.drivers}/share/glvnd/egl_vendor.d/50_mesa.json
        export LIBGL_DRIVERS_PATH=${ciqPkgs.mesa.drivers}/lib/dri
        export WEBKIT_DISABLE_COMPOSITING_MODE=1
        export GIO_MODULE_DIR=${ciqPkgs.glib-networking}/lib/gio/modules
      '';
      runScript = ciqPkgs.writeShellScript "ciq-exec" ''exec "$@"'';
    };
    # monkeyc writes default.jungle into the SDK's bin/, so the tools run
    # from a writable copy of the pinned SDK, one per store path.
    ciqSdkHome = pkgs.writeShellScriptBin "ciq-sdk-home" ''
      sdk=''${XDG_CACHE_HOME:-$HOME/.cache}/raring/${baseNameOf ciqSdk}
      if [ ! -e "$sdk/.ready" ]; then
        rm -rf "$sdk.tmp" "$sdk"
        mkdir -p "$(dirname "$sdk")"
        cp -r ${ciqSdk} "$sdk.tmp"
        chmod -R u+w "$sdk.tmp"
        touch "$sdk.tmp/.ready"
        mv "$sdk.tmp" "$sdk"
      fi
      echo "$sdk"
    '';
    ciqTools =
      map (tool:
        pkgs.writeShellScriptBin tool ''
          exec ${ciqFhs}/bin/ciq-fhs "$(${ciqSdkHome}/bin/ciq-sdk-home)/bin/${tool}" "$@"
        '') ["monkeyc" "monkeydo" "connectiq" "simulator" "barrelbuild" "era"]
      ++ [
        ciqSdkHome
        (pkgs.writeShellScriptBin "sdkmanager" ''
          exec ${ciqFhs}/bin/ciq-fhs ${ciqSdkManager}/bin/sdkmanager "$@"
        '')
      ];

    watchShell = pkgs.mkShell {
      packages = ciqTools ++ (with pkgs; [
        xvfb-run
        imagemagick
        xdotool
        iproute2
        jq
        just
        gitleaks
        p7zip
        (python3.withPackages (ps: [ps.pillow]))
      ]);
      shellHook = ''
        export RARING_WATCH_SHELL=1
        raring_root=$(git rev-parse --show-toplevel 2>/dev/null || true)
        if [ -n "$raring_root" ] && [ -f "$raring_root/watch/raring-app/monkey.jungle" ] &&
           ! git -C "$raring_root" config --get core.hooksPath >/dev/null; then
          git -C "$raring_root" config core.hooksPath .githooks
        fi
        unset raring_root
        # The developer key stays outside the repo; see docs/connect-iq.md.
        export CIQ_DEVELOPER_KEY=''${CIQ_DEVELOPER_KEY:-$HOME/.config/raring/ciq-developer-key.der}
        # Sets the simulator's clock for screenshots; it must match the FHS glibc.
        export CIQ_FAKETIME=${ciqPkgs.libfaketime}/lib/libfaketime.so.1
      '';
    };

  in {
    packages.${system} = { inherit (pkgs) gitleaks; };
    devShells.${system} = {
      default = watchShell;
      watch = watchShell;
    };
  };
}
