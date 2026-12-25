{ pkgs }:
let
  # The pinned Nixpkgs server lacks data/plugins-bundled. Only take the
  # three signed data source plugins from Grafana's matching OSS archive.
  version = "13.3.3";
  release = pkgs.fetchurl {
    url = "https://dl.grafana.com/grafana/release/13.3.3/grafana_13.3.3_47869993230_darwin_arm64.tar.gz";
    name = "grafana-13.3.3.darwin-arm64.tar.gz";
    hash = "sha256-joGH+tzK9h+4YeTf3LWbdhzEXbWHphwFRqUxjLzXvCU=";
  };
in
assert pkgs.grafana.version == version;
assert pkgs.stdenv.hostPlatform.system == "aarch64-darwin";
pkgs.runCommand "grafana-bundled-mini-${version}" { dontFixup = true; } ''
  mkdir -p "$out"
  tar -xzf ${release} -C "$out" --strip-components=3 \
    grafana-${version}/data/plugins-bundled/{prometheus,loki,tempo}
  for plugin in prometheus loki tempo; do
    test -s "$out/$plugin/plugin.json"
    test -s "$out/$plugin/MANIFEST.txt"
  done
''
