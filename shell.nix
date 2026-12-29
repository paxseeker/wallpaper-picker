{ pkgs ? import <nixpkgs> {} }:

pkgs.mkShell {
  buildInputs = with pkgs; [
    vala
    gtk4
    libadwaita
    json-glib
    libgee
    meson
    ninja
    pkg-config
    ffmpeg
  ];

  shellHook = ''
    # Make GTK's client-side file chooser schema available in the dev shell.
    export XDG_DATA_DIRS="''${GSETTINGS_SCHEMAS_PATH}:''${XDG_DATA_DIRS:-}"
  '';
}
