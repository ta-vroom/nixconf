{ ... }:

{
  # Rootless Podman services, each isolated under its own nologin system user.
  # Replace or remove `example-svc` when adding your real services.
  services.rootlessQuadlets.example-svc = {
    uid = 2000;
    units."example.container" = {
      unit = {
        description = "Example rootless whoami container";
      };
      container = {
        image = "docker.io/traefik/whoami:latest";
        autoUpdate = "registry";
        publishPort = [ "127.0.0.1:8080:80" ];
        userNs = "auto";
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
