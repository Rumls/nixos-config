{ config, pkgs, ... }:

# Login screen: greetd with tuigreet, a small text screen.
#
# Why not SDDM: after a logout it sometimes hung for good. Its login screen is a Wayland
# compositor of its own; when that exits a moment too late, the new session waits forever
# for the screen (seen 2026-12-19 and 2026-12-28). It also remembers one session for
# everybody, so `ai` got Plasma after `rumls`.
#
# Keys: Enter = next / log in, F3 = choose the session (Plasma or Sway), F12 = power off
# or restart. The session is remembered for each user.
let
  # Run the session from the user's login shell, as SDDM did, so desktop programs get the
  # variables set in home.nix / ai-home.nix too.
  loginShell = pkgs.writeShellScript "session-in-login-shell" ''
    exec "$SHELL" --login -c 'exec "$@"' login-session "$@"
  '';
in
{
  services.greetd = {
    enable = true;
    useTextGreeter = true;
    settings.default_session.command = builtins.concatStringsSep " " [
      "${pkgs.tuigreet}/bin/tuigreet"
      "--time"
      "--asterisks"
      "--remember" # the last user name
      "--remember-user-session"
      "--sessions /etc/wayland-sessions"
      "--session-wrapper ${loginShell}"
    ];
  };

  # A fixed path to the list of sessions, so the remembered choice survives rebuilds
  environment.etc."wayland-sessions".source =
    "${config.services.displayManager.sessionData.desktops}/share/wayland-sessions";

  # Unlock KDE's password store with the login password, as before
  security.pam.services.greetd.kwallet = {
    enable = true;
    package = pkgs.kdePackages.kwallet-pam;
  };

  # At logout PipeWire crashes (a bug of its own), KDE's crash reporter starts without a
  # screen, crashes too, reports that crash, and so on: 60 crash dumps per logout. Only
  # start the reporter while there is a screen to show it on.
  systemd.user.services."drkonqi-coredump-launcher@" = {
    overrideStrategy = "asDropin";
    enableDefaultPath = false;
    unitConfig.ConditionEnvironment = "WAYLAND_DISPLAY";
  };
}
