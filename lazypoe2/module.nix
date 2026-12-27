# NixOS module: `programs.lazypoe2.enable = true;`
{ config, lib, pkgs, ... }:

let
  cfg = config.programs.lazypoe2;
in
{
  options.programs.lazypoe2 = {
    enable = lib.mkEnableOption "LazyPoe2, a crafting and price check overlay for Path of Exile 2";

    package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.lazypoe2;
      defaultText = lib.literalExpression "pkgs.lazypoe2";
      description = "The LazyPoe2 package.";
    };
  };

  config = lib.mkIf cfg.enable {
    # System-wide, so KWin finds its .desktop file (which allows the screen read's captures).
    environment.systemPackages = [ cfg.package ];

    # The game's item copy (Ctrl + C) is pressed by a virtual keyboard. Only the user logged in at
    # this PC may make one (the same rule Steam uses for its controllers).
    boot.kernelModules = [ "uinput" ];
    services.udev.packages = [
      (pkgs.writeTextDir "lib/udev/rules.d/70-lazypoe2-uinput.rules" ''
        KERNEL=="uinput", SUBSYSTEM=="misc", TAG+="uaccess", OPTIONS+="static_node=uinput"
      '')
    ];
  };
}
