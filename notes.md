## Filament 1.4.0

[Pierwsze uruchomienie, tryby połączeń i instrukcja ze zrzutami ekranu](https://github.com/jakubwichnera87-byte/Filament/blob/v1.4.0/README.md)

Zaktualizuj Filament na telefonie i komputerze bez odinstalowywania poprzedniej wersji.

### Gdy wyłączysz komputer

Telefon nadal odbiera dane z Bambu Cloud przez Wi-Fi lub LTE i zapisuje magazyn lokalnie. Po uruchomieniu Filament na PC i wznowieniu aplikacji na telefonie magazyny synchronizują się przez sieć domową lub Tailscale. Telefon ponawia połączenie co 25 sekund podczas działania aplikacji. Jeśli Android ją uśpił, otwórz Filament.

- W instalatorze Windows możesz zaznaczyć **Autostart po zalogowaniu do Windows**. Aplikacja czeka na wybrany adres, także gdy sieć uruchomi się później.
- W **Magazyn → Wspólny magazyn** sprawdzisz liczbę lokalnych zapisów i czas ostatniej synchronizacji. Sprzeczne pomiary szpuli wymagają wskazania właściwej wartości. Ten sam wydruk rozlicza się raz.
- Do synchronizacji przez LTE uruchom Tailscale na obu urządzeniach w tej samej sieci Tailscale i wybierz adres Tailscale komputera. Nie przekierowuj portu na routerze.

### Drukowanie i statystyki

- Na Androidzie włącz **Ustawienia → Stałe powiadomienie i praca w tle**. Otwórz Filament w trakcie druku i rozwiń powiadomienie. Zobaczysz postęp, warstwę, czas do końca, szpulę, przewidywaną masę po wydruku i następną zmianę koloru, jeśli dane są dostępne. Widżet **Wydruk** wyświetla kolorowy pasek z planu G-code.
- Wykresy zużycia dziennego, miesięcznego i rocznego, ranking kolorów według liczby użyć lub gramów, koszt nieudanych zadań i szacunek płukania dyszy. Płukanie wchodzi w łączną masę zużycia. Gramy po nieudanym wydruku zatwierdzasz ręcznie.
- Powiadomienia o zmianie koloru, braku materiału i zakończeniu zadania, pomiary wilgotności, profile i przypomnienia o suszeniu, wydatki w PLN oraz prognoza zakupów na 30 dni.

### Instalacja i testy

Android 7+ i Windows 10/11 x64. APK jest podpisany dotychczasowym kluczem projektu. Instalator Windows nie ma podpisu Authenticode. Porównaj skrót pobranego pliku z **SHA256SUMS.txt**.

Testy obejmują lokalny MQTT i TLS, ponowne otwarcie obu baz, przerwane potwierdzenie, konflikty i rozliczenia. Instalator Windows sprawdzono w Wine. Pełny test na natywnym Windows, fizycznym telefonie z LTE i Tailscale oraz rzeczywistej A1 mini z Bambu Cloud pozostaje do wykonania. Android może ograniczyć działanie aplikacji w tle.
