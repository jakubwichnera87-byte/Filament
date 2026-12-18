# Filament 1.3

Niezależna aplikacja Flutter do monitorowania Bambu Lab A1 mini z AMS Lite oraz prowadzenia magazynu filamentów. Android i Windows łączą się z Bambu Cloud niezależnie. Projekt nie jest powiązany z producentem ani z Bambuddy.

[![Testy Filament](https://github.com/jakubwichnera87-byte/Filament/actions/workflows/flutter.yml/badge.svg)](https://github.com/jakubwichnera87-byte/Filament/actions/workflows/flutter.yml) · [Wydania testowe](https://github.com/jakubwichnera87-byte/Filament/releases) · [Poprzednie wydanie 1.1.0](https://github.com/jakubwichnera87-byte/Filament/releases/tag/v1.1.0)

![Filament na Windows z przykładowym wydrukiem wielokolorowym](docs/windows.png)

[Podgląd na Androidzie](docs/android.png) · [Kod aplikacji](lib) · [Testy](test)

## Filament 1.3.0 • wydanie testowe

### Aktywna szpula i następna zmiana

Na **Pulpicie**, tuż pod paskiem postępu, zobaczysz bieżący slot, numer, kolor, serię i pojemność szpuli. Przed drukowaniem połącz ją z magazynem w **AMS Lite → Przypisania szpul**. Panel obsługuje też uchwyt zewnętrzny. Pokazuje masę netto bez ciężaru szpuli.

- **Na starcie** to stan magazynu na początku monitorowania. Wartość **Teraz** szacujemy na podstawie postępu i ruchów ekstrudera dla danego koloru. Uwzględniamy powroty do wcześniej używanej szpuli i cofanie filamentu. Dla starszych planów bez ruchów ekstrudera używamy długości odcinków osi koloru.
- **Po wydruku** uwzględnia planowane zużycie szpuli na całej płycie. Gdy zabraknie materiału, w tym miejscu pojawi się liczba brakujących gramów. Znak ≈ oznacza szacunek. Brak danych, niezgodne przypisania i wymiana szpuli mogą uniemożliwić prognozę. Odczyty w trakcie druku nie zmieniają magazynu.
- Pod masami widać orientacyjny czas do zmiany i kolor kolejnego slotu. Czas wynika z planu G-code oraz postępu i pozostałego czasu z drukarki. Przy pauzie lub braku osi czasu pojawi się warstwa docelowa, jeżeli jest znana. Oznaczenie T wskazuje narzędzie bez pewnego przypisania slotu.

### Powiadomienia i widżety

W **Ustawieniach** lub po dotknięciu dzwonka w **Magazynie** włącz wybrane powiadomienia osobno na każdym urządzeniu. Android 13 i nowszy poprosi o zgodę. Dostępne są powiadomienia o zbliżającej się zmianie koloru (do 5 min przed zmianą), przełączeniu slotu, przewidywanym braku materiału w przypisanej szpuli, zakończeniu lub przerwaniu obserwowanego zadania i terminie kolejnego suszenia. W demo powiadomienia są wyłączone.

Na Androidzie przytrzymaj puste miejsce na ekranie głównym i wybierz **Widżety → Filament**. Dodaj **Wydruk** z postępem, pozostałym czasem i kolejną zmianą oraz **Szpulę** z aktualnym zapasem i prognozą. Dotknięcie widżetu otwiera aplikację. Widżety pokazują ostatni raport wraz z jego datą i godziną. Po zatrzymaniu aplikacji pozostanie ostatni zapis.

Jeżeli chcesz zminimalizować aplikację w trakcie wydruku, włącz **Monitoruj wydruk w tle** i otwórz Filament podczas drukowania. Usługa Androida wyświetla stałe powiadomienie. Widżety i alerty zależą od działającego procesu i połączenia z drukarką. Zamknięcie aplikacji, ograniczenia baterii oraz limity Androida dla usług synchronizacji danych mogą przerwać aktualizacje. Na Androidzie 15 i nowszym limit działania takiej usługi w tle wynosi łącznie 6 godzin w ciągu 24 godzin. System Windows wymaga uruchomionej aplikacji i włączonych powiadomień.

### Suszenie, koszty i plan zakupów

1. **Magazyn → Suszenie → Zapisz suszenie** pozwala wpisać wilgotność względną powietrza z higrometru przed i po suszeniu. Możesz zapisać temperaturę, czas i liczbę dni jako profil wariantu. Kolejne suszenie tego wariantu podpowie te wartości. Termin liczymy od końca najnowszego suszenia danej szpuli. Wpisz 0, aby wyłączyć przypomnienie. Aplikacja sprawdza zaległe terminy podczas działania i po uruchomieniu.
2. **Magazyn → Szpule → Zmień masę** zawiera opcjonalną cenę w PLN/kg dla całego wariantu. W **Ustawieniach → Koszt energii** podaj średnią moc w W oraz taryfę w PLN/kWh. Pulpit szacuje koszt planowanej płyty. **Historia → Rozliczenia szpul** pokazuje koszt rozliczonego materiału i szacowany koszt energii, jeśli znamy czas, moc i taryfę. Ceny znane w chwili rozliczenia są zapisywane. Przy braku ceny aplikacja może później użyć aktualnej stawki. Koszt nie obejmuje robocizny ani amortyzacji.
3. Na dole **Magazyn → Zakupy** znajdziesz prognozę na 30 dni. Dla każdego wariantu aplikacja zakłada takie samo zużycie jak w ostatnich 30 dniach, odejmuje gramy w magazynie i opakowania na liście, a brak zaokrągla w górę do pełnych opakowań. Do listy dodajesz je ręcznie. Przed początkiem historii Filament prognoza może użyć datowanych wpisów zużycia z importu SpoolPilot powiązanych ze szpulami. Krótka historia może zaniżać prognozę.

Aktualizacja z 1.1 lub 1.2 zachowuje bazę. Przed synchronizacją uaktualnij obie aplikacje do 1.3, aby obie rozumiały profile, pomiary, ceny i taryfę. Ustawienia powiadomień pozostają na urządzeniu.

### Przypisanie szpul i prognoza

1. Dodaj do **Magazynu** każdą fizyczną szpulę osobno albo zaimportuj kopię SpoolPilot. Wpisz pozostałą masę netto bez ciężaru pustej szpuli.
2. Przed drukowaniem wybierz drukarkę i otwórz **AMS Lite → Przypisania szpul**. Dotknij A1–A4 lub uchwytu zewnętrznego. Wybierz szpulę według numeru, materiału, koloru i miejsca. Aplikacja podpowiada znane RFID, o ile drukarka je raportuje. Identyfikator RFID powiązany z magazynem jest przechowywany jako skrót SHA-256. Po zmianie szpuli sprawdź przypisanie.
3. Po wykryciu zadania aplikacja próbuje pobrać pocięty plik z Bambu Cloud. Na **Pulpicie** pod osią kolorów sprawdź sekcję **Zapas na wydruk**. Prognoza obejmuje całą płytę. Jeżeli w slocie brakuje 25 g, aplikacja szuka zapasowej szpuli tego wariantu. Gdy łączna masa w magazynie jest za mała, można dodać brakujące opakowania do zakupów. Prognoza uwzględnia pozycje już na liście.
4. Filament odejmuje szacowane gramy po potwierdzeniu sukcesu przez chmurę, jeśli obserwował wydruk, zna masy narzędzi, ich mapowanie i przypisane szpule oraz ma wystarczający zapas. Szacunek pochodzi z G-code lub metadanych 3MF. Procent AMS nie służy do ważenia. To samo zadanie drukarki jest rozliczane tylko raz, również po ponownym połączeniu lub scaleniu danych.
5. Otwórz **Historia → Rozliczenia szpul**. Przerwany wydruk, brak podziału masy między kolory, zmiana szpuli podczas drukowania lub sprzeczne dane wymagają sprawdzenia. Wybierz **Sprawdź zużycie**, rozdziel gramy między szpule i zatwierdź. Dostępne są też **Skoryguj** i **Cofnij rozliczenie**. Zadania sprzed uruchomienia monitorowania i archiwum z importu nie zmniejszają stanu.

| Prognoza wielokolorowa | Przypisania AMS Lite |
| --- | --- |
| ![Prognoza i wskazanie zapasowej szpuli](docs/forecast.png) | ![Przypisanie szpul magazynu do czterech slotów](docs/slots.png) |

### Wspólny magazyn na Windows i Androidzie

1. Uruchom obie aplikacje w tej samej zaufanej sieci domowej. Możesz użyć **Otwórz magazyn bez logowania**. W **Magazynie** wybierz ikonę dwóch strzałek obok **Import**. Tryb demonstracyjny ma oddzielną bazę.
2. Na Windows wybierz prywatny adres IPv4 komputera i **Włącz połączenie Wi-Fi**. Jeśli zapora pyta o dostęp, ogranicz go do sieci prywatnej. Komputer nasłuchuje na wybranym adresie i porcie TCP 45489. Nie przekierowuj portu na routerze.
3. Na telefonie wybierz **Skanuj kod z Windows** i zezwól na dostęp do aparatu. Kod QR jest jednorazowy i ważny przez trzy minuty. Porównaj sześć cyfr na obu ekranach. Tylko przy zgodności wybierz na komputerze **Zezwól**. Telefon sprawdza certyfikat TLS komputera według odcisku z QR. Zachowaj kod dla siebie.
4. Na telefonie sprawdź podgląd. Program rozpoznaje wspólne identyfikatory oraz wpisy z tej samej kopii SpoolPilot. Przy różnicach wybierz **Telefon** lub **PC**. Dla dwóch odrębnych szpul o tym samym kolorze użyj **Zachowaj oba**. Po rozstrzygnięciu różnic wybierz **Zatwierdź scalenie**. Przed pierwszym scaleniem każda aplikacja zapisze własną kopię. Aby ją przywrócić, odłącz urządzenia i przejdź do **Kopie sprzed połączenia**. Przywrócenie zastąpi bieżący magazyn danego urządzenia.
5. Telefon sprawdza zmiany co 25 sekund, kiedy aplikacja może działać. Można też wybrać **Odśwież synchronizację**. Do wymiany zmian oba urządzenia muszą czasami pracować jednocześnie. W pozostałym czasie każde zapisuje dane lokalnie. Późniejsze konflikty wymagają rozstrzygnięcia na telefonie. Jeżeli dane zmienią się w trakcie zatwierdzania, odśwież podgląd.
6. Windows pamięta wybrany adres. Po zmianie adresu w routerze wybierz aktualny adres i sparuj telefon ponownie. **Wyłącz połączenie** zatrzymuje nasłuch. **Usuń parowanie na tym urządzeniu** usuwa lokalne powiązanie. W razie utraty telefonu usuń powiązanie na Windows.

Synchronizacja obejmuje szpule, przypisania, rozliczenia, suszenie, zakupy, progi, dodatkowe warianty i zaimportowane archiwum. Nazwy wydruków i notatki mogą zawierać prywatne informacje. Dane logowania Bambu, tokeny chmury i pliki G-code pozostają poza synchronizacją magazynu. Każde urządzenie ma własną sesję Bambu. Do samej synchronizacji nie jest potrzebne kolejne konto ani usługa internetowa.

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

- **Szpule → Dodaj szpulę** otwiera katalog. Wybierz **Szpula** przy kolorze, wpisz masę netto pełnej i bieżącej szpuli w gramach oraz opcjonalne miejsce przechowywania. Puste pole pozostałej masy nowej szpuli oznacza pełną szpulę. **Zmień masę** służy do ręcznego uaktualniania. Po zważeniu odejmij tarę przed wpisaniem masy netto.
- **Katalog** zawiera 342 warianty w 48 seriach Bambu Lab, w tym 20 wielokolorowych. Wpisz nazwę, kod lub kolor, np. „czarny PLA”. Filtry **Mam** i **Brak** uwzględniają łączny zapas. Jest to stan katalogu Bambu Studio dla wskazanej niżej wersji. Dostępność w sklepie i zgodność z A1 mini lub AMS Lite wymagają sprawdzenia.
- **Suszenie** zapisuje początek, temperaturę, czas w godzinach i minutach oraz notatkę dla konkretnej szpuli. Wpisy można edytować i usuwać. To dziennik bez sterowania suszarką.
- **Zakupy** sumują gramy wszystkich aktywnych szpul wariantu. Przy progu 150 g i zapasie 80 g + 870 g nie ma podpowiedzi zakupu. Gdy zostaje 80 g, aplikacja proponuje tyle opakowań, by przekroczyć próg. Próg domyślny 150 g i masa opakowania są edytowalne. Zapisz 0 g na pustej szpuli, by zachować historię i propozycje. Usunięcie szpuli kasuje jej dziennik.
- Przyjmij pojedynczą propozycję, wybierz **Dodaj wszystkie** lub dodaj ręcznie z katalogu. Zmiana zapasu aktualizuje zaakceptowane propozycje. Ręczne ilości pozostają na liście. **Kopiuj listę** kopiuje treść do schowka. **Kupione → Przyjmij** tworzy pełne szpule i usuwa pozycję z listy.

Magazyn i archiwum są przechowywane lokalnie w niezaszyfrowanej bazie magazyn.db, wspólnej dla kont w danej instalacji. Pozostają po wylogowaniu wraz z rozliczeniami, kopiami i ustawieniami parowania. Synchronizacja jest opcjonalna. Przed przekazaniem urządzenia usuń też dane aplikacji. Odinstalowanie w Windows może pozostawić dane w katalogu profilu użytkownika.

## Pierwsze uruchomienie z drukarką

1. W Bambu Handy przypisz drukarkę do globalnego konta Bambu Lab. Pozostaw wyłączony LAN Only. Nie włączaj Developer Mode.
2. Zainstaluj plik APK na Androidzie 7.0 lub nowszym albo instalator x64 na Windows 10 lub 11. Instalator Windows nie ma komercyjnego podpisu Authenticode. Przed instalacją porównaj SHA-256 z plikiem dostarczonym razem z aplikacją.
3. Uruchom Filament. Przycisk **Zobacz wersję demo** otwiera przykładowy wydruk bez logowania. Demo nie kontaktuje się z Bambu Cloud.
4. Na każdym urządzeniu zaloguj się niezależnie adresem e-mail i hasłem. Jeśli Bambu wymaga kodu z poczty lub aplikacji uwierzytelniającej, wprowadź go w aplikacji. Wybierz A1 mini z listy.
5. Rozpocznij wydruk z Bambu Studio lub Handy. Dotknij kolorowego odcinka, aby przejrzeć przełączenia. W ustawieniach można zmienić drukarkę, sprawdzić czas ostatniego raportu i wylogować się.

## Działanie i ograniczenia

- Do monitorowania drukarki wymagany jest internet i dostęp do globalnego API Bambu przez HTTPS oraz do brokera us.mqtt.bambulab.com przez TLS na porcie 8883. Połączenie z drukarką nie wymaga jej lokalnego adresu IP ani FTP. Lokalny tryb Wi-Fi służy wyłącznie do wymiany danych między aplikacjami.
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

## Stan testów

Automatyczne testy obejmują analizę G-code i 3MF, import SpoolPilot, rozliczenia, scalanie zmian offline, kontrolę certyfikatu TLS, ponowienie synchronizacji, lokalny broker MQTT, symulowane API Bambu oraz interfejs. Instalator Windows i aktualizację bazy z wersji 1.1 sprawdzono w Wine. Systemowe powiadomienia i widżety wymagają jeszcze weryfikacji na urządzeniach. Pełny test na natywnym Windows, fizycznym telefonie z aparatem, koncie Bambu Cloud oraz drukarce A1 mini pozostaje do wykonania.

## Test z drukarką

Sprawdź na własnej A1 mini logowanie, obecność drukarki, warstwę i bieżący slot w porównaniu z Handy. Rozpocznij jeden wydruk wielokolorowy z Bambu Studio oraz drugi z Handy. Na drugim urządzeniu otwórz panel w połowie drukowania. Sprawdź zmianę koloru na tej samej warstwie, zachowanie po chwilowej utracie internetu oraz start następnego zadania. Dostęp do plików z rzeczywistego konta nie został potwierdzony w środowisku kompilacji.

## Propozycje kolejnych funkcji

- Eksport i kopie magazynu, etykiety QR szpul, ważenie z tarą.
- Biblioteka modeli i kolejka planowanych wydruków.
- Harmonogram przeglądów i konserwacji.
- Równoczesny podgląd kilku drukarek i kamera w zakresie udostępnionym przez Bambu.

## Źródło katalogu i licencje

Dane katalogowe Bambu Lab pochodzą z [Bambu Studio](https://github.com/bambulab/BambuStudio/blob/e80c5de18619d4a242c687fe2684c53fe4501ed9/resources/profiles/BBL/filament/filaments_color_codes.json). Wybrano kod koloru, identyfikator filamentu, serię, angielską nazwę i próbki RGBA. Szczegóły oraz tekst licencji GNU AGPL v3 są w assets/catalog-source.txt i assets/BambuStudio-LICENSE.txt. Do ponownego wygenerowania zestawienia użyj polecenia poniżej z plikiem źródłowym.

~~~sh
dart run tool/catalog.dart filaments_color_codes.json
~~~

Czcionka Open Sans jest dostarczana na licencji Apache 2.0. Informacje o autorach i pełny tekst licencji zawiera fonts/LICENSE.txt. Informacje o licencjach bibliotek Flutter są dołączane przez narzędzia Flutter w pliku NOTICES.Z.
