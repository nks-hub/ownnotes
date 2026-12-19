# OwnNotes

[English](README.md)

OwnNotes je klient Nextcloud Notes pro Android, iOS, Windows, macOS a Linux.
Poznámky ukládá také do zařízení, aby šly upravovat bez připojení.
Na serveru zůstávají obyčejné soubory Markdown a kategorie odpovídají složkám.

![OwnNotes na počítači s kategoriemi, seznamem poznámek a otevřeným nákupním seznamem](docs/screenshots/cs/desktop-notebook.png)

## Co je implementované

- Více účtů, přihlášení přes Nextcloud Login Flow v2 a bezpečné úložiště přístupových údajů.
- Lokální databáze SQLite, průběžné ukládání, synchronizace a ruční řešení konfliktů.
- Poznámka se otevře s naformátovanými nadpisy a seznamy. Klepnutím na odstavec ho můžeš upravit a použít nástroje pro formátování. K dispozici je i celý zdrojový text, seznamy úkolů, šablony, historie úprav a hledání v poznámce.
- Kategorie, oblíbené, uložené pohledy a filtry pro přílohy, úkoly a stav synchronizace.
- Přílohy s frontou přenosů, sdílení přes Nextcloud a příjem obsahu z jiných aplikací na mobilu.
- Widgety na Androidu a iOS. Světlý a tmavý vzhled, čeština, angličtina a němčina na všech platformách.
- Rozložení se seznamem a editorem vedle sebe na širších obrazovkách.
- Synchronizace na pozadí v Androidu přes WorkManager; systém rozhoduje o skutečném čase spuštění.
- Volitelné Sentry a Rybbit, zapínané nastavením při sestavení.

Tento seznam popisuje kód. Rozsah automatických a fyzických testů je uveden
v [historii](docs/history.md); otevřené úkoly jsou v [TODO.md](TODO.md).
Starší audity popisují své uvedené revize, nikoli vždy dnešní stav.

## Snímky obrazovky

| Poznámky | Kategorie |
| --- | --- |
| <img src="docs/screenshots/cs/mobile-notes.png" width="270" alt="Seznam poznámek v telefonu s úryvky, oblíbenými položkami a počtem úkolů"> | <img src="docs/screenshots/cs/mobile-categories.png" width="270" alt="Nabídka kategorií se složkami a počtem poznámek v každé z nich"> |

| Náhled Markdownu v tmavém režimu | Zdrojový text |
| --- | --- |
| <img src="docs/screenshots/cs/mobile-editor.png" width="270" alt="Nákupní seznam se zaškrtávacími políčky a formátovanými odstavci"> | <img src="docs/screenshots/cs/mobile-source.png" width="270" alt="Stejná poznámka se značkami pro nadpisy a úkoly a s nástroji pro formátování"> |

## Otevřené části

Export ZIP obsahuje poznámky Markdown, ale zatím nejde o úplnou obnovitelnou
zálohu s metadaty a přílohami. Otevřené jsou také serverová historie a koš,
synchronizace na pozadí v iOS a `notify_push`.

SQLite databáze není šifrovaná. Fyzický Fold, tablet, QR přihlášení kamerou
a některé scénáře iOS stále vyžadují ověření podle TODO. Sestavení aplikace
samo o sobě nedokládá funkčnost těchto scénářů.

## Instalace na mobil

Pro Android je OwnNotes na [Google Play](https://play.google.com/store/apps/details?id=com.nkshub.nextcloudnotes), pro iPhone a iPad v [App Storu](https://apps.apple.com/app/ownnotes/id6824816611). Zkušební sestavení pro iOS jsou v [TestFlightu](https://testflight.apple.com/join/sJGsK1Dq).

## Instalace na počítači

Balíčky najdete ve [vydáních na GitHubu](https://github.com/nks-hub/ownnotes/releases). Ve Windows spusťte instalátor nebo rozbalte přenosný ZIP. Na macOS rozbalte ZIP a přesuňte OwnNotes do Aplikací. Na Linuxu rozbalte archiv a spusťte `./ownnotes/ownnotes`. Linuxové sestavení pro x86-64 vyžaduje prostředí odpovídající Ubuntu 24.04, GTK 3 a systémovou klíčenku. Nahrávání hlasu používá nástroje PulseAudio a FFmpeg.

## Run and verify

Flutter is pinned to **3.47.7** (`.flutter-version`), Dart **3.13.5**. Use the
committed dependency lockfiles. Install hooks after cloning:

```bash
git config user.name LuRy
git config user.email lury@lury.cz
git config core.hooksPath .githooks
bash tool/check.sh
bash tool/check_mobile.sh
cd apps/mobile
flutter run
```

`check_mobile.sh` serializes Flutter tests using `flock` on Linux/macOS systems
with that command installed. Windows runners must serialize this checkout too.
Build-host SDK telemetry is suppressed by the verification scripts. On restricted
root containers, `TAR_OPTIONS=--no-same-owner` may be needed for SDK extraction.

The app is **OwnNotes**, `com.nkshub.nextcloudnotes` on Android and iOS, and
ships through Google Play. A build to test beside the installed app uses
`--android-project-arg=candidate=true`, which gives
`com.nkshub.nextcloudnotes.candidate` labelled "OwnNotes Candidate". Release
builds need `apps/mobile/android/key.properties` (gitignored) pointing at the
upload keystore; there is no fallback to the debug key. GitHub CI includes an
Android debug build.

## Documentation

- [Implementation plan](docs/architecture/implementation-plan.md)
- [Synchronization invariants](docs/architecture/synchronization.md)
- [Development workflow](docs/architecture/development.md)
- [Candidate behavior and limitations](docs/architecture/candidate.md)
- [Evidence and remaining gates](docs/acceptance/status.md)
- [Protocol sources](contracts/notes/README.md)
- [Original supplied research](docs/research/original-plan.cs.md)

Licence MIT, viz [LICENSE](LICENSE).

## Historie hvězdiček

[![Graf historie hvězdiček](https://api.star-history.com/svg?repos=nks-hub/ownnotes&type=Date)](https://www.star-history.com/?repos=nks-hub%2Fownnotes&type=date)
