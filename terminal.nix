{ config, pkgs, ... }:

# System-level shell bits only. The actual zsh / kitty / fzf configuration
# lives in home.nix (home-manager), per user.
{
	environment.systemPackages = with pkgs; [
		neovim
		wget
		btop
		git
	];

	# Needed system-wide so zsh is a valid login shell
	programs.zsh = {
		enable = true;
		# home-manager runs compinit itself; avoid running it twice (slow startup)
		enableGlobalCompInit = false;
	};

	users.users.rumls.shell = pkgs.zsh;

	# Lets zsh complete commands from system packages (home-manager docs recommendation)
	environment.pathsToLink = [ "/share/zsh" ];

	# Font used by kitty and VS Code terminal (icons in prompt need a Nerd Font)
	fonts.packages = with pkgs; [
		nerd-fonts.jetbrains-mono
	];
}
