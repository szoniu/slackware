#!/usr/bin/env bash
# mirrors.sh — Slackware mirror list
source "${LIB_DIR}/protection.sh"

# Slackware mirrors
# Format: URL
readonly -a SLACKWARE_MIRRORS=(
    "https://repo-default.slackware.com"
    "https://repo-fi.slackware.com"
    "https://repo-de.slackware.com"
    "https://repo-us.slackware.com"
    "https://mirrors.servercentral.com/voidlinux"
    "https://void.sakamoto.pl"
    "https://mirror.clarkson.edu/voidlinux"
    "https://mirror.puzzle.ch/voidlinux"
    "https://ftp.swin.edu.au/voidlinux"
    "https://void.webconverger.org"
    "https://mirror.aarnet.edu.au/pub/voidlinux"
    "https://ftp.lysator.liu.se/pub/voidlinux"
)

# get_mirror_list_for_dialog — Return mirror list formatted for dialog menu
get_mirror_list_for_dialog() {
    local url
    for url in "${SLACKWARE_MIRRORS[@]}"; do
        local label
        case "${url}" in
            *repo-default*) label="Default (auto)" ;;
            *repo-fi*)      label="Finland" ;;
            *repo-de*)      label="Germany" ;;
            *repo-us*)      label="USA (official)" ;;
            *servercentral*) label="USA (ServerCentral)" ;;
            *sakamoto*)     label="Poland" ;;
            *clarkson*)     label="USA (Clarkson)" ;;
            *puzzle*)       label="Switzerland" ;;
            *swin*)         label="Australia (Swinburne)" ;;
            *webconverger*) label="Singapore" ;;
            *aarnet*)       label="Australia (AARNet)" ;;
            *lysator*)      label="Sweden" ;;
            *)              label="${url}" ;;
        esac
        echo "${url}"
        echo "${label}"
    done
}
