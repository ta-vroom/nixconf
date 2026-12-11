{ ... }:

{
  # Rootless Podman services, each isolated under its own nologin system user.
  # Replace or remove `example-svc` when adding your real services.
  services.rootlessQuadlets.example-svc = {
    uid = 2000;

    # Declare sops-nix secrets owned by `example-svc` (mode 0400):
    # sopsSecrets = [ "example_env" ];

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
        # Add `config` to args above if referencing sops secret paths:
        # environmentFile = config.sops.secrets.example_env.path;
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
