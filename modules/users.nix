{ pkgs, ... }:

{
  # Define human user accounts. Don't forget to set a password with 'passwd'.
  users.users.tristan = {
    isNormalUser = true;
    shell = pkgs.fish;
    extraGroups = [ "wheel" ]; # Enable 'sudo' / Polkit admin for the user.
    packages = with pkgs; [
      tree
    ];
  };
}
