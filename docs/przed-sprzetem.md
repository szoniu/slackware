# Całość przed sprzętem: co sprawdzone i czym

Etap 7 (#8). Sprawdzenie całego instalatora w maszynie wirtualnej, zanim ruszy na prawdziwy komputer. Zasada: „sprawdzone” znaczy zimny start zainstalowanego systemu albo prawdziwy przebieg w maszynie. Wynik z testu jednostkowego na zaślepkach jest osobno oznaczony, bo dowodzi tylko logiki.

## Tabela dowodów

Dowód z etapów 0-6 to przebieg z 28-29.12.2026 na live ISO Voida (`void-live-x86_64-20250202-base`) i `-current` z 28.12.2026, chyba że napisano inaczej.

| Obietnica | Dowód sprzed etapu 7 | Etap 7 |
|---|---|---|
| **Start** | | |
| Dowolny live ISO z siecią | tylko Void; nazwy pakietów innych dystrybucji ze spisów, nieuruchomione | |
| Brakujące narzędzia instalator doinstaluje | Void (`curl`, `xz`, `gpg`, `cryptsetup`) | |
| Podpisy sprawdzają się na każdym live ISO | Void (GnuPG 2.5.24); ryzyko z Fedorą tylko opisane | |
| Odmowa przy 32-bitowym UEFI | test na zaślepkach | |
| Odmowa przy włączonym Secure Boocie | test na zaślepkach | |
| Wi-Fi w kreatorze | test na zaślepkach i wektor klucza z normy; prawdziwe połączenie nie | |
| **Kreator** | | |
| Kreator i instalacja jednym ciągiem | tylko krótka lista (etap 1); od etapu 2 kreator tylko na sucho | |
| Wstecz i zmiana wyborów | test na zaślepkach | |
| `--dry-run` nie zmienia dysku | maszyna, każdy etap | |
| `--configure` zapisuje plik, a `--install` go bierze | test na zaślepkach | |
| Preset zapisany na jednej maszynie działa na drugiej | test na zaślepkach | |
| **Dysk** | | |
| Nietknięte inne dyski | logika wyboru dysku; maszyna z jednym dyskiem | |
| Kolejność dysków inna po restarcie | odtworzone na kodzie i pętlach, nie na dwóch dyskach maszyny | |
| ext4 i xfs z pełnym zestawem | nie; ext4 tylko partycjonowanie i montowanie | |
| Próg 40 GB i zapas na pakiety | policzone z pomiaru, dysk maszyny ma 45 GB | |
| **Pakiety** | | |
| Zły podpis albo suma zatrzymuje instalację | maszyna (`instalacja.sh most`), krótka lista | |
| Prawdziwy serwer pakietów | krótka lista (etap 1); pełny zestaw tylko z kopii | |
| Lista starsza niż 30 dni wymaga zgody | test na zaślepkach | |
| Brak sieci w trakcie pobierania | test na zaślepkach | |
| Pełny dysk w trakcie | test na zaślepkach | |
| **Wznowienie** | | |
| `--resume` w każdej fazie | odcięcie tylko w `pkg_install` (krótka lista) | |
| Po wznowieniu żaden plik nie jest pusty ani stary | baza pakietów i `po-starcie.sh`; treści plików nikt nie porównał z pakietami | |
| `--resume` z zamkniętego kontenera, także po złym haśle | maszyna, etap 2 | |
| **System** | | |
| LUKS2 z Argon2id, jedno hasło, trzy warianty | maszyna, zimny start, etap 2 | |
| Plasma, SDDM, dźwięk, sieć, polkit, blokada, wyłączenie | maszyna, etap 4 | |
| mango i niri po wizardzie z dotfiles | maszyna, system ze stanu z 19.10.2026, etap 5 | |
| Aktualizacja, start z migawki, cofnięcie | maszyna, pełny zestaw z Plasmą, etap 4 | |
| Aktualizacja i cofnięcie, gdy są też mango i niri | aktualizacja tak (etap 5), cofnięcie nie | |
| Zegar sprzętowy i `ntpd` (#12) | nie było | |
| Drukowanie i SSH włączane tak, jak mówi README | SSH w każdej próbie; CUPS nie | |
| Aktualizacja bez migawek, zwykłym `slackpkg` | `slackpkg update` tak, `upgrade-all` nie | |
