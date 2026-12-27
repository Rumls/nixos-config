{ config, pkgs, ... }:

# System-level pieces of the development environment.
# User-level tools (Claude Code, VS Code, node, bun, uv...) are in home.nix.
{
	# NixOS can't run generic prebuilt Linux binaries out of the box.
	# nix-ld provides a loader so they work. Needed for:
	#   - claude-mem's vector search (uv downloads its own Python + native wheels)
	#   - VS Code extensions / language servers that download binaries
	#   - npx / bunx tools that ship native binaries (many MCP servers)
	programs.nix-ld.enable = true;

	nix.settings = {
		auto-optimise-store = true;
		trusted-users = [ "root" "rumls" ];
	};

	# Keep the store from growing forever
	nix.gc = {
		automatic = true;
		dates = "weekly";
		options = "--delete-older-than 14d";
	};
}
