{ config, pkgs, ... }:

# Local AI
#
#   Engine : Strata (github.com/Niko1221/Strata). The `ai` user installs it into its own
#            home (~/.local/share/strata), it is not a Nix package. It spreads a big
#            mixture-of-experts model over GPU + RAM + SSD: all experts in RAM, the
#            most-used ones also in VRAM, a lookup table on the SSD.
#            Web page and API on http://127.0.0.1:8080, reachable from this PC only.
#   Model  : Qwen3.8-Flash-Next, size IQ3_XXS (43 GB of experts in RAM, ~83 GB on disk).
#
# Nothing here starts at boot. Strata uses RAM/VRAM only between `strata launch` and
# `strata launch --stop`. Logging out stops it too (login.nix).
{
	##############################################
	####### LET STRATA'S PREBUILT BINARIES RUN ###

	# Strata ships ordinary Linux binaries. nix-ld (enabled in dev.nix) covers the usual
	# libraries; this adds the NVIDIA driver's libcuda / libnvidia-ml, which NixOS keeps
	# out of the usual paths. The list is merged with nix-ld's defaults.
	programs.nix-ld.libraries = [ config.hardware.nvidia.package ];

	# Strata locks the model's experts in RAM (tens of GB) so the GPU can read them fast.
	# The normal limit is 8 MB. Only raised for `ai`.
	security.pam.loginLimits = [
		{ domain = "ai"; type = "-"; item = "memlock"; value = "unlimited"; }
	];

	##############################################
	################# 'ai' USER ##################

	# Separate account with its own home. Not in `wheel` (no sudo), and /home/rumls is
	# private (mode 700), so what runs here can't read or change your main user's files.
	# The password is not stored here: set it once with `sudo passwd ai`.
	users.users.ai = {
		isNormalUser = true;
		description = "Local AI";
		shell = pkgs.zsh;
	};

	# When `ai` logs out, end everything it left running. Without this a leftover helper kept
	# its session half open, and its programs went on in the background. Other users: no change.
	services.logind.settings.Login.KillOnlyUsers = "ai";

	# Its desktop, terminal and shell
	home-manager.users.ai = import ./ai-home.nix;

	# Start `ai` in Sway from the first login (login.nix remembers the last choice after that)
	systemd.tmpfiles.rules = [
		"f /var/cache/tuigreet/lastsession-path-ai 0644 greeter greeter - /etc/wayland-sessions/sway.desktop"
	];

	##############################################
	############ MINIMAL SWAY SESSION ############

	# Adds "Sway" to the login screen's session list, next to Plasma. A bare desktop leaves
	# more RAM and VRAM for the model. Its settings are in ai-home.nix.
	programs.sway = {
		enable = true;
		# Sway refuses to start on the NVIDIA driver without this
		extraOptions = [ "--unsupported-gpu" ];
		wrapperFeatures.gtk = true;
		# The default adds foot, wmenu, brightnessctl... for every user. The tools this
		# session needs are in ai-home.nix instead.
		extraPackages = [ ];
	};
}
