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
}
