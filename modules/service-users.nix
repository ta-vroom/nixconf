{ ... }:

{
  # Rootless Podman services, each isolated under its own nologin system user.
  # Replace or remove `example-svc` when adding your real services.
  services.rootlessQuadlets.example-svc = {
    uid = 2000;
    units."example.container" = ''
      [Unit]
      Description=Example rootless whoami container

      [Container]
      Image=docker.io/traefik/whoami:latest
      AutoUpdate=registry
      PublishPort=127.0.0.1:8080:80

      [Service]
      Restart=always

      [Install]
      WantedBy=default.target
    '';
  };
}
