# Filament 1.1

Niezależna aplikacja Flutter do monitorowania Bambu Lab A1 mini z AMS Lite oraz prowadzenia magazynu filamentów. Android i Windows łączą się z Bambu Cloud niezależnie. Projekt nie jest powiązany z producentem ani z Bambuddy.

![Filament na Windows z przykładowym wydrukiem wielokolorowym](docs/windows.png)

[Podgląd na Androidzie](docs/android.png) · [Kod aplikacji](lib) · [Testy](test)

## Stan wersji 1.1.0

Wersja do testów. Sprawdzono import SpoolPilot, bazę magazynu, interfejs, analizę plików G-code i 3MF oraz połączenie z lokalnym brokerem MQTT przez TLS. Testy API korzystają z symulowanych odpowiedzi. Logowanie do Bambu Cloud i odczyt danych z fizycznej A1 mini czekają na weryfikację.

## Import kopii SpoolPilot

1. Na ekranie startowym wybierz **Otwórz magazyn bez logowania** lub przejdź do **Magazyn** po zalogowaniu. Wersja demonstracyjna działa na osobnej, nietrwałej bazie i nie udostępnia importu.
2. Wybierz **Import → Wybierz plik JSON**. Wskaż SpoolPilot_AutoBackup lub eksport o tej samej strukturze w formacie UTF-8 do 32 MB. Obsługę sprawdzono na kopii w formacie 8.3.0 z aplikacji 8.4.8.
3. Sprawdź podsumowanie, w tym łączną masę nowych szpul oraz liczbę pominiętych rekordów. Do tej chwili można anulować bez zapisu. **Importuj** zapisuje dane w jednej transakcji.
4. Filament rozpoznaje ponownie wczytane wpisy według identyfikatorów w jednej bazie SpoolPilot. Kolejne kopie z tego samego źródła dodają nowe rekordy. Przy różnicach można zaznaczyć aktualizację pojemności, masy, miejsca i stanu archiwalnego rozpoznanych szpul. Używaj tej opcji wyłącznie dla nowszej kopii. Domyślnie lokalne zmiany zostają zachowane.
5. Otwórz ponownie **Import**, aby przejrzeć archiwalne szpule, wydruki, zużycie, modele i konserwację. Każda kategoria ma wyszukiwarkę. Zaimportowane podsumowania są niezależne od historii i statystyk Bambu Cloud. Zużycie z dawnych wydruków nie jest odejmowane ponownie.

Import uwzględnia masę netto z remaining_g lub różnicę między label_weight i weight_used, etykiety przypisanych slotów, próg dla nowych wariantów, daty i notatki suszenia, otwarte zakupy oraz liczbę wkładów refill. Pozycje kupione i automatyczne sugestie z kopii są pomijane. Nowe propozycje wynikają z aktualnego zapasu. Szpule archiwalne zachowują powiązania z suszeniem i nie zwiększają stanu magazynu. Warianty są dopasowywane według marki, serii i nazwy lub jednoznacznego koloru HEX. Dodatkowe kolory innych marek pozostają dostępne do wyszukania w katalogu.

To import danych obsługiwanych przez Filament. Archiwum przechowuje wybrane pola opisowe, bez plików modeli i zdjęć. Import nie odtwarza całej konfiguracji SpoolPilot, połączeń z drukarką, sesji, haseł, kluczy, adresów sieciowych ani zadań oczekujących. Nie łącz kopii z niezależnych baz o nakładających się numerach. Istniejące rekordy suszenia, zakupów i archiwum pozostają bez zmian, także gdy starszy wpis ma inną treść w kolejnej kopii. Zachowaj oryginalną kopię prywatnie.

## Magazyn, suszenie i zakupy

![Szpule i zapasy w wersji demo](docs/magazyn.png)

- **Szpule → Dodaj szpulę** otwiera katalog. Wybierz **Szpula** przy kolorze, wpisz masę netto pełnej i bieżącej szpuli w gramach oraz opcjonalne miejsce przechowywania. Puste pole pozostałej masy nowej szpuli oznacza pełną szpulę. **Zmień masę** służy do ręcznego uaktualniania. Magazyn nie odejmuje automatycznie zużycia z telemetrii AMS.
- **Katalog** zawiera 342 warianty w 48 seriach Bambu Lab, w tym 20 wielokolorowych. Wpisz nazwę, kod lub kolor, np. „czarny PLA”. Filtry **Mam** i **Brak** uwzględniają łączny zapas. Jest to stan katalogu Bambu Studio dla wskazanej niżej wersji. Dostępność w sklepie i zgodność z A1 mini lub AMS Lite wymagają sprawdzenia.
- **Suszenie** zapisuje początek, temperaturę, czas w godzinach i minutach oraz notatkę dla konkretnej szpuli. Wpisy można edytować i usuwać. To dziennik bez sterowania suszarką.
- **Zakupy** sumują gramy wszystkich aktywnych szpul wariantu. Przy progu 150 g i zapasie 80 g + 870 g nie ma podpowiedzi zakupu. Gdy zostaje 80 g, aplikacja proponuje tyle opakowań, by przekroczyć próg. Próg domyślny 150 g i masa opakowania są edytowalne. Zapisz 0 g na pustej szpuli, by zachować historię i propozycje. Usunięcie szpuli kasuje jej dziennik.
- Przyjmij pojedynczą propozycję, wybierz **Dodaj wszystkie** lub dodaj ręcznie z katalogu. Zmiana zapasu aktualizuje zaakceptowane propozycje. Ręczne ilości pozostają na liście. **Kopiuj listę** kopiuje treść do schowka. **Kupione → Przyjmij** tworzy pełne szpule i usuwa pozycję z listy.

Magazyn i archiwum są przechowywane lokalnie w niezaszyfrowanej bazie magazyn.db, wspólnej dla kont w danej instalacji. Pozostają po wylogowaniu i nie synchronizują się między urządzeniami. Przed przekazaniem urządzenia usuń też dane aplikacji. Odinstalowanie w Windows może pozostawić dane w katalogu profilu użytkownika.

## Pierwsze uruchomienie z drukarką

1. W Bambu Handy przypisz drukarkę do globalnego konta Bambu Lab. Pozostaw wyłączony LAN Only. Nie włączaj Developer Mode.
2. Zainstaluj plik APK na Androidzie 7.0 lub nowszym albo instalator x64 na Windows 10 lub 11. Instalator Windows nie ma komercyjnego podpisu Authenticode. Przed instalacją porównaj SHA-256 z plikiem dostarczonym razem z aplikacją.
3. Uruchom Filament. Przycisk **Zobacz wersję demo** otwiera przykładowy wydruk bez logowania. Demo nie kontaktuje się z Bambu Cloud.
4. Na każdym urządzeniu zaloguj się niezależnie adresem e-mail i hasłem. Jeśli Bambu wymaga kodu z poczty lub aplikacji uwierzytelniającej, wprowadź go w aplikacji. Wybierz A1 mini z listy.
5. Rozpocznij wydruk z Bambu Studio lub Handy. Dotknij kolorowego odcinka, aby przejrzeć przełączenia. W ustawieniach można zmienić drukarkę, sprawdzić czas ostatniego raportu i wylogować się.

## Działanie i ograniczenia

- Do monitorowania drukarki wymagany jest internet i dostęp do globalnego API Bambu przez HTTPS oraz do brokera us.mqtt.bambulab.com przez TLS na porcie 8883. Aplikacja nie używa lokalnego adresu IP, FTP ani osobnego serwera.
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

## Źródło katalogu i licencje

Dane katalogowe Bambu Lab pochodzą z [Bambu Studio](https://github.com/bambulab/BambuStudio/blob/e80c5de18619d4a242c687fe2684c53fe4501ed9/resources/profiles/BBL/filament/filaments_color_codes.json). Wybrano kod koloru, identyfikator filamentu, serię, angielską nazwę i próbki RGBA. Szczegóły oraz tekst licencji GNU AGPL v3 są w assets/catalog-source.txt i assets/BambuStudio-LICENSE.txt. Do ponownego wygenerowania zestawienia użyj polecenia poniżej z plikiem źródłowym.

~~~sh
dart run tool/catalog.dart filaments_color_codes.json
~~~

Czcionka Open Sans jest dostarczana na licencji Apache 2.0. Informacje o autorach i pełny tekst licencji zawiera fonts/LICENSE.txt. Informacje o licencjach bibliotek Flutter są dołączane przez narzędzia Flutter w pliku NOTICES.Z.
