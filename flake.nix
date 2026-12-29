{
  description = "Wallpaper picker GUI for NixOS/niri";

  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";

  outputs = { self, nixpkgs }:
    let
      systems = [ "x86_64-linux" "aarch64-linux" ];
      forAllSystems = f: nixpkgs.lib.genAttrs systems
        (system: f nixpkgs.legacyPackages.${system});
    in {
      packages = forAllSystems (pkgs:
        let
          wallpaper-picker = pkgs.stdenv.mkDerivation {
            pname = "wallpaper-picker";
            version = "0.1.0";
            src = self;

            nativeBuildInputs = with pkgs; [
              meson
              ninja
              pkg-config
              vala
              wrapGAppsHook4
            ];

            buildInputs = with pkgs; [
              gtk4
              libadwaita
              json-glib
              libgee
            ];

            makeWrapperArgs = [
              "--prefix" "PATH" ":" (pkgs.lib.makeBinPath [ pkgs.ffmpeg ])
            ];

            meta = with pkgs.lib; {
              description = "Wallpaper picker GUI";
              platforms = platforms.linux;
              mainProgram = "wallpaper-picker";
            };
          };
        in {
          default = wallpaper-picker;
          wallpaper-picker = wallpaper-picker;
        });

      devShells = forAllSystems (pkgs: {
        default = pkgs.mkShell {
          packages = with pkgs; [
            meson
            ninja
            pkg-config
            vala
            gtk4
            libadwaita
            json-glib
            libgee
            ffmpeg
          ];

          shellHook = ''
            # Make GTK's client-side file chooser schema available in the dev shell.
            export XDG_DATA_DIRS="${pkgs.gtk4}/share/gsettings-schemas/gtk4-${pkgs.gtk4.version}:''${XDG_DATA_DIRS:-}"
          '';
        };
      });
    };
}
