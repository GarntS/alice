{
  description = "alice - Flutter-first Wayland bar";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  };

  outputs = { self, nixpkgs }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forAllSystems = f: nixpkgs.lib.genAttrs systems (system: f (import nixpkgs { inherit system; }));
    in
    {
      packages = forAllSystems (pkgs: {
        alicebar = pkgs.callPackage ./nix/package.nix {
          buildFlutterApplication = pkgs.flutter.passthru.buildFlutterApplication;
        };
        default = pkgs.callPackage ./nix/package.nix {
          buildFlutterApplication = pkgs.flutter.passthru.buildFlutterApplication;
        };
      });

      devShells = forAllSystems (pkgs:
        let
          linuxLibraries = with pkgs; [
            alsa-lib
            atk
            at-spi2-atk
            cairo
            dbus
            gdk-pixbuf
            glib
            gtk3
            gtk-layer-shell
            harfbuzz
            libepoxy
            libglvnd
            mesa
            libxkbcommon
            pango
            stdenv.cc.cc.lib
            stdenv.cc.libc
            wayland
            zlib
          ];
        in
        {
          default = (pkgs.mkShell.override { stdenv = pkgs.clangStdenv; }) {
            packages = with pkgs; [
              cargo
              clang
              cmake
              dart
              flutter
              flutter_rust_bridge_codegen
              ninja
              pkg-config
              rustc
              rustfmt
              clippy
              wayland-scanner
            ] ++ linuxLibraries;

            LD_LIBRARY_PATH = pkgs.lib.makeLibraryPath linuxLibraries;

            shellHook = ''
              export CC=${pkgs.clang}/bin/clang
              export CXX=${pkgs.clang}/bin/clang++
              export CMAKE_C_COMPILER="$CC"
              export CMAKE_CXX_COMPILER="$CXX"
              # GTK/libepoxy dlopen EGL. Include a Mesa vendor matching this
              # shell's libc, as the host driver may use a newer Nixpkgs libc.
              # Keep host vendors available as well (e.g. proprietary NVIDIA).
              export __EGL_VENDOR_LIBRARY_DIRS="${pkgs.mesa}/share/glvnd/egl_vendor.d:/run/opengl-driver/share/glvnd/egl_vendor.d''${__EGL_VENDOR_LIBRARY_DIRS:+:$__EGL_VENDOR_LIBRARY_DIRS}"
              export XDG_CACHE_HOME="$PWD/.cache"
              export PUB_CACHE="$PWD/.pub-cache"
              export CARGO_HOME="$PWD/.cargo-home"

              mkdir -p "$XDG_CACHE_HOME" "$PUB_CACHE" "$CARGO_HOME"

              echo "alice dev shell ready"
              echo "  flutter: $(command -v flutter)"
              echo "  clang++: $(command -v clang++)"
              echo "  pkg-config: $(command -v pkg-config)"
              echo "  flutter_rust_bridge_codegen: $(command -v flutter_rust_bridge_codegen)"
            '';
          };
        });
    };
}
