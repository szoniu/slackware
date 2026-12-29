# Pulpit: KDE Plasma i logowanie

Co instalator ustawia poza tym, co daje dystrybucja, i dlaczego. Próby z 29.12.2026 na `-current` z 28.12.2026.

## Kto za co odpowiada

| Sprawa | Dystrybucja | Instalator (`lib/desktop.sh`) | Wizard z dotfiles |
|---|---|---|---|
| Pakiety | komplet: Plasma 6.7.6, SDDM, X, Mesa, PipeWire, BlueZ | instaluje wszystkie 1917 | dodatki do rice'u |
| Ekran logowania | `rc.4` uruchamia SDDM | poziom 4 w `/etc/inittab`, gdy jest na czym rysować | zastaje włączony, nie zmienia |
| Klawiatura poza konsolą | US | układ z kreatora: X (SDDM) i `/etc/xdg/kxkbrc` (Plasma) | ustawienia konta |
| Tło | obraz Breeze | gładki `#4682B4`: SDDM, blokada, pulpit nowego konta | tapeta rice'u |
| Uprawnienia w oknach | hasło roota | hasło użytkownika z `wheel`, jak w `sudo` | bez zmian |
| Dźwięk | `/etc/xdg/autostart/pipewire.desktop` | nic | uruchamia go w swoich sesjach |
| Bluetooth, sieć | `rc.bluetooth` włączony, `rc.networkmanager` nie | włącza obie | nic |
| Kompozytory | brak | mango i niri (etapy 5 i 6) | bierze zastane, buduje resztę |

Instalator nie pisze do katalogu domowego. Wszystko jest ustawieniem domyślnym systemu, więc dostaje je też konto założone później, a wybór użytkownika ma pierwszeństwo.

## Dlaczego tak

- **Czarny ekran (void#38).** Pakiety nie zależą od karty graficznej. Przed włączeniem poziomu 4 instalator sprawdza, czy jest SDDM, serwer X, Mesa i sesja Plasmy. Gdy czegoś brakuje, system startuje do konsoli, a podsumowanie mówi dlaczego.
- **Klawiatura.** `rc.keymap` działa tylko na konsoli. SDDM rysuje na serwerze X, a Plasma na Waylandzie serwera X nie pyta, więc potrzebne są dwa pliki. Nazwy map konsoli i XKB się różnią: `et` to w XKB Etiopia, a `la` Laos. Przy cyrylicy i grece pierwszy jest układ US, bo inaczej nie da się wpisać nazwy konta; przełącza Alt+Shift.
- **Tło pulpitu** ustawia skrypt w `/usr/share/plasma/shells/org.kde.plasma.desktop/contents/updates/`. Plasma uruchamia każdy taki skrypt raz na konto. Zmiana plików motywu wróciłaby przy aktualizacji pakietu.
- **`theme.conf.user`** to plik, który SDDM czyta po `theme.conf` motywu i do którego zapisują też Ustawienia systemowe.

## Gdy ekran logowania jest czarny

Konsole tekstowe `Ctrl+Alt+F1` do `F6` działają także na poziomie 4. Start bez grafiki: w GRUB-ie `e`, na końcu wiersza `linux` dopisać `3`, potem Ctrl+X. Na stałe: `id:3:initdefault:` w `/etc/inittab`.
