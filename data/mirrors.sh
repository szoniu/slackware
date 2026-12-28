#!/usr/bin/env bash
# mirrors.sh — Slackware package servers
source "${LIB_DIR}/protection.sh"

# Pairs: URL, label. The URL is the directory that holds slackware64-current/.
# https only, taken from https://mirrors.slackware.com/mirrorlist/; each one
# served slackware64-current/CHECKSUMS.md5.asc on 28.12.2026.
readonly -a SLACKWARE_MIRRORS=(
    "https://mirrors.slackware.com/slackware"                          "Automatic (nearest mirror)"
    "https://ftp.slackware.pl/pub/slackware"                           "Poland"
    "https://sunsite.icm.edu.pl/pub/Linux/slackware"                   "Poland (ICM)"
    "https://ftp6.gwdg.de/pub/linux/slackware"                         "Germany (GWDG)"
    "https://mirror.netcologne.de/slackware"                           "Germany (NetCologne)"
    "https://mirror.nl.leaseweb.net/slackware"                         "Netherlands (Leaseweb)"
    "https://slackware.nl/slackware"                                   "Netherlands (slackware.nl)"
    "https://mirrors.dotsrc.org/slackware"                             "Denmark"
    "https://ftp.accum.se/mirror/slackware.com"                        "Sweden"
    "https://www.mirrorservice.org/sites/ftp.slackware.com/pub/slackware" "United Kingdom"
    "https://mirrors.kernel.org/slackware"                             "USA (kernel.org)"
    "https://mirrors.xmission.com/slackware"                           "USA (XMission)"
    "https://mirror.aarnet.edu.au/slackware"                           "Australia (AARNet)"
)

# get_mirror_list_for_dialog — one line per dialog_menu argument
get_mirror_list_for_dialog() {
    printf '%s\n' "${SLACKWARE_MIRRORS[@]}"
}
