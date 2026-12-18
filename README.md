# Filament 1.0

Niezależna aplikacja Flutter do monitorowania Bambu Lab A1 mini z AMS Lite. Android i Windows łączą się z Bambu Cloud niezależnie. Projekt nie jest powiązany z producentem ani z Bambuddy.

![Filament na Windows z przykładowym wydrukiem wielokolorowym](docs/windows.png)

[Podgląd na Androidzie](docs/android.png) · [Kod aplikacji](lib) · [Testy](test)

## Stan wersji 1.0.0

Wersja do testów. Sprawdzono interfejs, analizę plików G-code i 3MF oraz połączenie z lokalnym brokerem MQTT przez TLS. Testy API korzystają z symulowanych odpowiedzi. Logowanie do Bambu Cloud i odczyt danych z fizycznej A1 mini czekają na weryfikację.

## Pierwsze uruchomienie

1. W Bambu Handy przypisz drukarkę do globalnego konta Bambu Lab. Pozostaw wyłączony LAN Only. Nie włączaj Developer Mode.
2. Zainstaluj plik APK na Androidzie 7.0 lub nowszym albo instalator x64 na Windows 10 lub 11. Instalator Windows nie ma komercyjnego podpisu Authenticode. Przed instalacją porównaj SHA-256 z plikiem dostarczonym razem z aplikacją.
3. Uruchom Filament. Przycisk **Zobacz wersję demo** otwiera przykładowy wydruk bez logowania. Demo nie kontaktuje się z Bambu Cloud.
4. Na każdym urządzeniu zaloguj się niezależnie adresem e-mail i hasłem. Jeśli Bambu wymaga kodu z poczty lub aplikacji uwierzytelniającej, wprowadź go w aplikacji. Wybierz A1 mini z listy.
5. Rozpocznij wydruk z Bambu Studio lub Handy. Dotknij kolorowego odcinka, aby przejrzeć przełączenia. W ustawieniach można zmienić drukarkę, sprawdzić czas ostatniego raportu i wylogować się.

## Działanie i ograniczenia

- Wymagany jest internet i dostęp do globalnego API Bambu przez HTTPS oraz do brokera us.mqtt.bambulab.com przez TLS na porcie 8883. Aplikacja nie używa lokalnego adresu IP, FTP ani osobnego serwera.
- Aplikacja subskrybuje raporty wybranego urządzenia. Po subskrypcji wysyła wyłącznie żądanie pełnego statusu pushall. Nie uruchamia, nie zatrzymuje i nie zmienia parametrów wydruku. Po powrocie na pierwszy plan odświeża dane. System może wstrzymać połączenie w tle.
- Integracja korzysta z nieoficjalnych interfejsów Bambu. Ich dostępność, dodatkowe zabezpieczenia logowania, firmware i zmiany w chmurze mogą wpływać na działanie. Przy odrzuceniu sesji zaloguj się ponownie. Nie podawaj hasła, kodu ani tokenu w zgłoszeniach błędów.
- Plan kolorów wymaga dostępnego w chmurze pociętego pliku. Filament sprawdza adres z MQTT oraz profil dopasowany do urządzenia i zadania. Przy wielu płytach potrzebny jest właściwy numer. Niedostępny, wygasły lub niejednoznaczny plik powoduje ponowienie próby. Podgląd telemetrii działa niezależnie. Nie ma ręcznego importu.
- Maksymalny rozmiar pobieranego pliku wynosi 256 MiB, a rozpakowanego G-code 512 MiB. Tymczasowe pliki są usuwane po analizie. W pamięci lokalnej pozostaje wyliczony plan.
- Oś czasu powstaje przez interpolację między znacznikami M73. Pozycja, numer zmiany i czas do przełączenia są szacunkami. Pauzy, kalibracja, zmiana prędkości i rozdzielczość raportów mają wpływ na dokładność. Bez znaczników czasu używana jest oś warstw. A1–A4 oznaczają fizyczne sloty, T0–T3 oznaczają narzędzia projektu, gdy nie ustalono mapowania.
- Statystyki obejmują wczytaną historię zakończonych i przerwanych zadań z chmury. Starsze strony można pobrać w Historii. Projektowa masa całej płyty może zawyżać faktyczne zużycie przy przerwaniu wydruku. Miniatury zależą od dostępności adresu w chmurze.
- Hasło służy wyłącznie do uwierzytelnienia w Bambu. Token, e-mail i wybór drukarki zapisuje flutter_secure_storage. Historia i wyniki analizy są w lokalnej bazie SQLite, bez szyfrowania bazy. Przed oddaniem urządzenia lub odinstalowaniem aplikacji użyj funkcji wylogowania i usunięcia historii.

## Kompilacja ze źródeł

Użyta wersja to Flutter 3.38.9 z Dart 3.10.8. Uruchamiaj polecenia w głównym katalogu aplikacji.

~~~sh
flutter pub get
flutter analyze
flutter test
~~~

Test MQTT używa lokalnego brokera TLS z efemerycznym certyfikatem. Na Linuksie potrzebny jest OpenSSL oraz biblioteka libsqlite3.so. Test brokera jest pomijany na Windows. Żaden test nie wymaga prywatnego konta Bambu.

### Android

Potrzebne są JDK 17 lub 21, Android SDK 36, NDK 28.2.13676358 i CMake 3.22.1. Do kompilacji wydania ustaw FILAMENT_STORE_FILE na pełną ścieżkę pliku PKCS12 z aliasem filament i FILAMENT_PASSWORD na hasło magazynu i klucza. Plik i hasło przechowuj poza źródłami. Do aktualizacji istniejącej instalacji jest potrzebny ten sam klucz. Nowy klucz dla osobnej instalacji można wygenerować poleceniem poniżej.

~~~sh
keytool -genkeypair -storetype PKCS12 -keystore filament.p12 -alias filament -keyalg RSA -keysize 3072 -validity 10000
flutter build apk --release
~~~

Na Windows skrypt packaging/build-android.ps1 może pobrać hasło w ukrytym polu. Wynik to build/app/outputs/flutter-apk/app-release.apk.

### Windows

Na Windows x64 zainstaluj Flutter, Visual Studio 2022 z pakietem Desktop development with C++ oraz Inno Setup 6 z polskimi tłumaczeniami. Uruchom w PowerShell skrypt packaging/build-windows.ps1. W razie niestandardowej instalacji umieść ISCC.exe w PATH. Skrypt wykorzystuje standardowy host Flutter z katalogu windows.

Pakiet EXE dostarczony razem z tym wydaniem powstał w środowisku Linux z użyciem silnika Flutter Windows x64, kompilatora gen_snapshot dla Windows w Wine, MinGW i NSIS 3.11. Alternatywny host z packaging/desktop.cpp używa bezpośrednio Flutter Windows C API. Rejestrację wtyczek Dart zapewnia Flutter, a SQLite i DPAPI są dostępne przez FFI. Konfiguracja packaging/filament.nsi pakuje pliki z build/desktop. Windows instaluje aplikację dla bieżącego użytkownika.

## Test z drukarką

Sprawdź na własnej A1 mini logowanie, obecność drukarki, warstwę i bieżący slot w porównaniu z Handy. Rozpocznij jeden wydruk wielokolorowy z Bambu Studio oraz drugi z Handy. Na drugim urządzeniu otwórz panel w połowie drukowania. Sprawdź zmianę koloru na tej samej warstwie, zachowanie po chwilowej utracie internetu oraz start następnego zadania. Dostęp do plików z rzeczywistego konta nie został potwierdzony w środowisku kompilacji.

## Licencje

Czcionka Open Sans jest dostarczana na licencji Apache 2.0. Informacje o autorach i pełny tekst licencji zawiera fonts/LICENSE.txt. Informacje o licencjach bibliotek Flutter są dołączane przez narzędzia Flutter w pliku NOTICES.Z.
