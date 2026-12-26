{ pkgs, ... }:
{
  home.packages = with pkgs; [
    arp-scan
    awscli2
    doctl
    nmap
    opentofu
    pulumi
    restic
    skopeo
    tofu-ls
  ];
}
