#!/usr/bin/env bash
# tests/e2e/okna.sh — okna kreatora obsługiwane klawiszami maszyny; wczytują to
# kreator.sh i czlowiek.sh, które ustawiają HERE i OUT
vm() { bash "${HERE}/vm.sh" "$@"; }

n=0
# KONSOLA=3: na live ISO z pulpitem pierwsza jest zajęta, więc kreator idzie na trzeciej.
# vcsu podaje znaki; vcs numery glifów, które tylko przy części czcionek są kodami ASCII.
# EKRAN_PLIK: Fedora od wydania 44 rysuje konsole sama (kmscon) i w jądrze jest pusto.
# Wtedy instalator działa pod script, a ekranem jest wszystko od ostatniego czyszczenia.
tekst() {
    local k="${KONSOLA:-1}"
    if [[ -n "${EKRAN_PLIK:-}" ]]; then
        vm ssh "python3 -c 'import re,sys; d=open(sys.argv[1],\"rb\").read()[-60000:].decode(\"utf-8\",\"replace\"); d=re.split(r\"\\x1b\\[2J\",d)[-1]; print(re.sub(r\"\\x1b[\\[\\]][0-9;?]*[A-Za-z]\",\"\",d))' ${EKRAN_PLIK}" 2>/dev/null
        return
    fi
    vm ssh "iconv -f UTF-32LE -t UTF-8 /dev/vcsu${k} 2>/dev/null || tr -d '\\0' < /dev/vcs${k}" 2>/dev/null
}
# ekran <nazwa> <tytuł okna> <klawisz | t:tekst>
ekran() {
    local i przed
    n=$(( n + 1 ))
    for i in $(seq 1 100); do
        if [[ "$(tekst)" == *"$2"* ]]; then break; fi
        [[ ${i} -lt 100 ]] || { vm shot "${OUT}/brak.png"; echo "BŁĄD: nie ma okna '$2' (brak.png)" >&2; exit 1; }
        sleep 0.4
    done
    # Szybszej odpowiedzi okno nie przyjmuje
    sleep 1
    vm shot "${OUT}/$(printf %02d "${n}")-$1.png"
    przed=$(tekst)
    klawisz "$3"
    # Dwa okna po sobie miewają ten sam tytuł, więc dalej dopiero, gdy to zniknie
    for i in $(seq 1 50); do if [[ "$(tekst)" != "${przed}" ]]; then break; fi; sleep 0.2; done
}
# t:tekst — wpisz i Enter; n:tekst — to samo zamiast podpowiedzianej wartości; k:a b c — klawisze po kolei
klawisz() {
    local k
    case "$1" in
        t:*) vm qmp type "${1#t:}\\n" ;;
        n:*) vm qmp key ctrl-u; sleep 0.3; vm qmp type "${1#n:}\\n" ;;
        k:*) for k in ${1#k:}; do vm qmp key "${k}"; sleep 0.4; done ;;
        *)   vm qmp key "$1" ;;
    esac
}
# zaloguj_konsole — root na pierwszej konsoli live ISO
zaloguj_konsole() {
    vm qmp type 'root\n'; sleep 1
    vm qmp type 'voidlinux\n'; sleep 2
}
