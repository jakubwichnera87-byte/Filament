## Filament 1.4.1

Ta aktualizacja przywraca powiązania między wydrukami i szpulami w historii SpoolPilot. Rozpoznaje wydruki wielokolorowe, zachowuje podział gramów między szpule i oznacza możliwe duplikaty do sprawdzenia.

### Jak uzupełnić historię po aktualizacji

1. Zainstaluj aktualizację na telefonie i komputerze bez odinstalowywania poprzedniej wersji.
2. Otwórz **Magazyn → Import → Wybierz plik JSON**. Wskaż tę samą kopię SpoolPilot, z której pochodzi archiwum.
3. Wybierz **Uzupełnij historię**. Ta operacja zachowuje aktualny zapas, zakupy i suszenie. Przy włączonej synchronizacji wystarczy wykonać ją na jednym urządzeniu.
4. W **Magazyn → Import → Wydruki** włącz filtr **Do sprawdzenia**. Jeśli brakuje potwierdzonego przypisania, wybierz szpule i wpisz gramy ręcznie. **Zapisz w historii** aktualizuje raporty bez ponownego odejmowania materiału.

W menu szpuli znajdziesz **Wydruki tej szpuli**. W historii Bambu Cloud Filament rozpoznaje zgodne zadania na podstawie identyfikatorów drukarki i zadania. Korekty bieżących rozliczeń w **Sprawdź rozliczenie** nadal zmieniają stan magazynu.

### Pliki do pobrania

- **Filament-1.4.1.apk** dla Androida 7 lub nowszego, podpisany dotychczasowym kluczem projektu.
- **Filament-Setup-1.4.1-x64.exe** dla Windows 10 i 11 x64. Instalator nie ma podpisu Authenticode.
- **SHA256SUMS.txt** zawiera sumy SHA-256 obu instalatorów.

[Instrukcja i konfiguracja synchronizacji](https://github.com/jakubwichnera87-byte/Filament/blob/v1.4.1/README.md) · [Zmiany względem 1.4.0](https://github.com/jakubwichnera87-byte/Filament/compare/v1.4.0...v1.4.1)
