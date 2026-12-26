{
  lib,
  pkgs,
  username,
  ...
}:
let
  src = ../../pkgs/mac-mini/observability;
  plugins = import ../../pkgs/mac-mini/observability/plugins.nix { inherit pkgs; };
  config = "${src}/config";
  observe = pkgs.runCommand "mac-mini-observe" { } ''
    export HOME="$TMPDIR" GOMAXPROCS=2
    ${pkgs.prometheus.cli}/bin/promtool check config ${config}/prometheus.yaml
    ${pkgs.grafana-loki}/bin/loki -config.file=${config}/loki.yaml -verify-config=true
    ${pkgs.tempo}/bin/tempo -config.file=${config}/tempo.yaml -config.verify=true
    ${pkgs.opentelemetry-collector-contrib}/bin/otelcol-contrib validate --config=${config}/collector.yaml
    ${pkgs.python3}/bin/python3 -IB ${src}/test.py
    mkdir -p "$out/bin"
    cat > "$out/bin/mac-mini-observe" <<'SCRIPT'
    #!${pkgs.bash}/bin/bash
    export MINI_GRAFANA=${pkgs.grafana}/bin/grafana
    export GRAFANA_HOME=${pkgs.grafana}/share/grafana GF_PATHS_BUNDLED_PLUGINS=${plugins}
    export MINI_LOKI=${pkgs.grafana-loki}/bin/loki MINI_TEMPO=${pkgs.tempo}/bin/tempo
    export MINI_PROMETHEUS=${pkgs.prometheus}/bin/prometheus
    export MINI_NODE=${pkgs.prometheus-node-exporter}/bin/node_exporter
    export MINI_COLLECTOR=${pkgs.opentelemetry-collector-contrib}/bin/otelcol-contrib
    exec ${pkgs.python3}/bin/python3 -IB ${src}/observe.py "$@"
    SCRIPT
    chmod +x "$out/bin/mac-mini-observe"
  '';
  roles = [
    "prometheus"
    "node"
    "loki"
    "tempo"
    "collector"
    "grafana"
    "sample"
  ];
  job =
    role:
    lib.nameValuePair "mini-observe-${role}" {
      environment = {
        HOME = "/Users/${username}";
        USER = username;
        LOGNAME = username;
        PATH = "/usr/bin:/bin:/usr/sbin:/sbin";
      };
      serviceConfig = {
        Label = "org.nixos.mini-observe-${role}";
        UserName = username;
        ProgramArguments = [
          "/bin/sh"
          "-c"
          "/bin/wait4path /nix/store && exec ${observe}/bin/mac-mini-observe run ${role}"
        ];
        RunAtLoad = true;
        ThrottleInterval = 20;
      }
      // (if role == "sample" then { StartInterval = 30; } else { KeepAlive = true; });
    };
in
{
  environment.systemPackages = [ observe ];
  # System jobs can start before an Aqua session. No service runs as root.
  launchd.daemons = builtins.listToAttrs (map job roles);
}
