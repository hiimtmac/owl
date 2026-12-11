# Optional: source from your shell profile on the agent machine so notifications carry SSH
# context. Owl only displays and copies these values; it never sends credentials.
export OWL_SSH_HOST="$(hostname -f)"   # or the machine's MagicDNS name on your personal tailnet
export OWL_SSH_USER="$USER"
# export OWL_SSH_PORT=22
# Inside tmux, name the session so the phone can show an attach command.
if [ -n "$TMUX" ]; then export OWL_TMUX_SESSION="$(tmux display-message -p '#S')"; fi
