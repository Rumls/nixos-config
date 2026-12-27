{ config, pkgs, ... }:

{
	environment.systemPackages = with pkgs; [
		rusty-path-of-building # built from a pinned GitHub release (overlay in flake.nix)
		# steam itself comes from programs.steam.package below
	];

	hardware.graphics = {
		enable = true;
		enable32Bit = true;
	};

	services.xserver.videoDrivers = [ "nvidia" ];

	hardware.nvidia = {
		modesetting.enable = true;
		powerManagement.enable = true; # keeps VRAM contents across suspend
		open = true;
		nvidiaSettings = true;
		package = config.boot.kernelPackages.nvidiaPackages.stable;
	};

	programs.steam = {
		enable = true;
		remotePlay.openFirewall = true;
		localNetworkGameTransfers.openFirewall = true;

		package = pkgs.steam.override {
			# Steam's web helper (store/library UI) held ~850 MB of VRAM and ~30% CPU
			# even while a game was running. Render it on the CPU instead, so the
			# game gets that VRAM. The Steam UI may scroll a bit less smoothly.
			# Revert: delete this line.
			extraArgs = "-cef-disable-gpu";

			# Passed to Steam and every game it starts.
			extraEnv = {
				# NVIDIA's shader cache is trimmed once it hits its size limit, so
				# shaders get rebuilt again (stutter). Never trim it.
				__GL_SHADER_DISK_CACHE_SKIP_CLEANUP = "1";
			};
		};
	};

	# Only active for games launched with `gamemoderun %command%` in Steam's
	# launch options: CPU performance governor + higher process priority.
	programs.gamemode = {
		enable = true;
		settings.general.renice = 10;
	};

	hardware.steam-hardware.enable = true;

	# PoE2 crafting / price check overlay (Alt+V, Alt+F over an item). Built from ./lazypoe2.
	# Starts from the app menu (LazyPoe2) and lives in the tray.
	programs.lazypoe2.enable = true;

	# The RTX 4070 Ti was sitting at its 84 °C limit and throttling for ~1/2 of a
	# session. Capping power at 250 W (stock 285 W) costs a few % FPS and runs it
	# noticeably cooler and quieter. Uncomment to enable; clean the dust first.
	# systemd.services.nvidia-power-limit = {
	# 	description = "Cap NVIDIA GPU power limit";
	# 	wantedBy = [ "multi-user.target" ];
	# 	after = [ "systemd-modules-load.service" ];
	# 	serviceConfig = {
	# 		Type = "oneshot";
	# 		ExecStart = "${config.hardware.nvidia.package.bin}/bin/nvidia-smi -pl 250";
	# 	};
	# };
}
