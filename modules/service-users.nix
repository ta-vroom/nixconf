{ config, lib, ... }:
let
  secrets = lib.mapAttrs (_: s: s.path) config.sops.secrets;
in
{
  # Rootless Podman services, each isolated under its own nologin system user.
  # Replace or remove `example-svc` when adding your real services.
  services.rootlessQuadlets.example-svc = {
    # Optional: override the auto-assigned deterministic UID (50000-59999).
    # uid = 50000;

    autoUpdate = {
      enable = true;
      dates = "daily";
      rollback = true;
    };

    autoPrune = {
      enable = true;
      dates = "weekly";
      all = true;
      until = "168h";
      volumes = false;
    };

    # Declare sops-nix secrets owned by `example-svc` (mode 0400):
    # secrets.example_env = { };

    volumes.data = { };

    containers.example = {
      unit = {
        description = "Example rootless whoami container";
      };
      container = {
        image = "docker.io/traefik/whoami:latest";
        autoUpdate = "registry";
        publishPort = [ "127.0.0.1:8080:80" ];
        userNs = "auto";
        # environment = {
        #   TZ = "America/New_York";
        # };
        # environmentFile = secrets.example_env;
        volume = [
          "data.volume:/data"
          # Immutable config from the Nix store (add `pkgs` to args above):
          # "${pkgs.writeText "example.conf" "key=value\n"}:/etc/example/example.conf:ro"
        ];
      };
      service = {
        restart = "always";
      };
      install = {
        wantedBy = "default.target";
      };
    };
  };
}
