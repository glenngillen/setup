{ pkgs, ... }:
{
  home = {
    packages = with pkgs; [
      # dev tools
      curl
      wget
      vim
      tmux
      htop
      btop
      tree

      # misc
      nil
      biome
      nixfmt
      yt-dlp

      # fonts
      nerd-fonts.atkynson-mono
      nerd-fonts.fira-code
      nerd-fonts.fira-mono
      nerd-fonts.droid-sans-mono
    ];
  };
}
