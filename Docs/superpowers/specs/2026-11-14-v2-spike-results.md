# Vorversuche 2.0 — Ergebnisse

Stand: 2026-11-17 · Xcode 27.1, iOS-27.x-Simulatoren.

## V4 — Statusleiste (Task 6)

**Frage:** Bleibt `simctl status_bar override` über Teststarts hinweg erhalten?

**Ergebnis (iOS): ja.** Der echte `Runner` lief gegen `Example/` auf „iPhone 18 Pro Max“ (vom Runner gebootet, danach
heruntergefahren). Beide App-Starts des Laufs (`testDetail` und `testTabs`, je ein eigener `launch()`) zeigen in den
Rohbildern 09:41, volles Netz, WLAN und vollen Akku; `simctl ui … appearance light` wirkt ebenfalls (das manuelle
Vergleichsbild ohne Runner zeigt die Systemzeit und den Dunkelmodus des Simulators). Ein erneutes Setzen unmittelbar vor
`test-without-building` ist deshalb **nicht** nötig. Rohbilder: 1320×2868 (iPhone 6,9").
**Offen:** tvOS hat keine Statusleiste (kein Override); watchOS wird in Task 16 geprüft.

## Weitere Beobachtungen aus Task 6

- **Anhangsnamen:** `xcresulttool export attachments` liefert `suggestedHumanReadableName` als
  `sa2v2__<Name>_<Index>_<UUID>.png` — genau das Format, das `ShotProtocol.parse` erwartet. `manifest.json` ist unter
  `Tests/ScreenshotCoreTests/Fixtures/manifest.json` abgelegt (Geräte-ID anonymisiert).
- **Dynamic Island:** In den Rohbildern der Simulatoren fehlt sie (Hardware); der Composer zeichnet sie (Task 8).
- **Tab-Leiste und `accessibilityIdentifier`:** SwiftUI-`TabView` reicht den Identifier **nicht** an die Tab-Leisten-Buttons
  weiter (weder per `Label` im `tabItem` noch per `Tab(...)`-API noch am `.tabItem`-Ergebnis). Der Identifier landet am
  Inhalt des Tabs (`Other`, erst nach Auswahl vorhanden). Folge: `tap(id: "tab.…")` kann Tabs in SwiftUI-Apps nicht
  erreichen. Das Beispiel wählt Tabs deshalb per Position (`app.tabBars.buttons.element(boundBy:)`, sprachunabhängig).
  Betrifft die Migration der Apps (Task 18 / Spec 11): Tabs nicht über `tap(id:)` ansprechen.
- **Hänger:** Ein `xcodebuild test`, das parallel zu `swift build`/`swift test` im selben Paket lief, blieb nach dem
  letzten Testfall stehen (Ergebnisbündel im Zustand `Staging`). Ohne Parallellauf trat es nicht auf. Der `Runner` hat
  derzeit keine Zeitüberschreitung.

## V1 — iPhone Duo (Task 13)

Simulator „iPhone Duo“ (iOS 27.1), Beispiel-App, Test mit `XCUIScreen.screens`, dazu `simctl io … --display=…`.

| Frage | Ergebnis |
|---|---|
| (a) Auf welchem Display erscheint die App? | Nach dem Booten ist das Gerät **zugeklappt** (Hinge 0°): Außendisplay (`primary`, 1398×2034, 466×678 pt) ist an, das Innendisplay (`primary-1`) ist schwarz. Die App läuft auf dem Außendisplay, `XCUIScreen.main` ist das Außendisplay. **Aufgeklappt** (flach, 180°) läuft die App auf dem **Innendisplay**, dann im **Querformat** (Fenster 951×669 pt, Bild 2853×2007 px); `XCUIScreen.main.screenshot()` liefert dann weiterhin das (inaktive) Außendisplay. |
| (b) `XCUIScreen.screens` | **Zwei** Bildschirme, Reihenfolge wie im Geräteprofil: `[0]` = `primary` (Außen), `[1]` = `primary-1` (Innen). `screens[i].screenshot()` liefert jeweils das ganze Display. |
| (c) Programmatisch umschalten? | **Nicht gefunden.** Weder `simctl` (kein Unterbefehl; `simctl ui` kennt nur appearance, increase_contrast, content_size), noch `XCUIDevice`/`XCUIScreen` (keine API in den Headern), noch eine öffentliche CoreSimulator-/SimulatorKit-Schnittstelle. Die Hinge-Haltung ist nur in Simulator.app bedienbar (und über das Simulator-Werkzeug dieser Claude-Sitzung, das keine Xcode-Komponente ist). Sie bleibt **nicht** über `shutdown`/`boot` erhalten (danach wieder zugeklappt). |
| (d) `simctl io <udid> screenshot --display=primary-1` | Liefert 2007×2853 bzw. 2853×2007 px. **Zugeklappt: schwarz.** Aufgeklappt: Inhalt der App. |

**Folgerung.** Außendisplay (`iphone-duo-outer`) funktioniert vollautomatisch mit dem normalen Weg. Das Innendisplay verlangt, dass das Gerät **aufgeklappt** ist, und dafür gibt es keinen öffentlichen programmatischen Weg. Der „von außen“-Weg (`simctl io`) löst das Problem nicht, weil das Innendisplay zugeklappt schwarz bleibt. Umgesetzt ist die Bildschirmwahl im Test (`SA2_DISPLAY` → `XCUIScreen.screens[n]`, mit Prüfung, dass die App auf diesem Display läuft). Offene Entscheidung für Matthias: siehe Bericht zu Task 13.

## Der Hänger von `xcodebuild` (Task 11/13/14) — Ursache gefunden

Nach dem Ende der Tests blieb `xcodebuild test-without-building` gelegentlich für Minuten (tvOS: immer) hängen; das Ergebnisbündel
stand dabei im Zustand `Staging`. `sample` auf den Prozess zeigt `XCTHRunDestinationAllocator.collectSimulatorDiagnostics →
XCTHProcessInvocation.simCtlDiagnose`: `xcodebuild` startet nach dem Lauf `simctl diagnose` und wartet auf dessen Ende; dieser Prozess
blieb in unseren Läufen hängen. **Abhilfe:** `-collect-test-diagnostics never`. Damit lief der Apple-TV-Lauf in 17 s durch (vorher
> 10 min, abgebrochen). Der Runner übergibt die Option jetzt immer; Zeitlimit und einmalige Wiederholung bleiben als Sicherung.

## tvOS (Task 14)

- `simctl ui … appearance` wird von tvOS-Simulatoren abgelehnt („Runtime does not support userInterfaceStyle“). Der Runner setzt es
  dort nicht und lehnt `dark` für tvOS-Targets mit klarer Meldung ab (`"appearances": ["light"]`).
- Navigation im Beispiel: `XCUIRemote.shared.press(.right)`; im `TabView` wechselt der Inhalt, sobald der Tab den Fokus hat.
  Der Inhalt erscheint dabei wie von tvOS gewohnt abgedunkelt (Fokus liegt auf der Tab-Leiste).

## V2 — Mac (Task 15): blockiert durch fehlende UI-Automatisierung (zurückgestellt, siehe Issue #6)

Ein macOS-Beispiel (`DemoMac`, `DemoMacUITests`, ad-hoc signiert, Fenster bei `-UITEST` fest 1280×800 pt) baute; es wurde wieder aus dem Baum genommen und liegt in der Git-Historie (Commit „wip(example): macOS target“ auf `v2`). Der UI-Testlauf scheitert aber
vor dem ersten Test: `Failed to initialize for UI testing … Timed out while enabling automation mode.`
`DevToolsSecurity -status` meldet „Developer mode is currently disabled“, `automationmodetool` „Automation Mode is disabled. This device
requires user authentication to enable Automation Mode.“ Beides sind Systemeinstellungen, die eine Admin-Authentifizierung brauchen
und nicht von der Automatisierung gesetzt werden dürfen. Damit ist offen: V2 (Fenster-Screenshot mit runden Ecken/Transparenz, Fenstergröße),
die Tab-Navigation unter macOS, der Mac-Lauf und der Dunkelmodus-Lauf. Mac und Watch sind aus dem ersten 2.0-Stand ausgeklammert und im Issue #6 festgehalten.

### V1, Nachtrag: GUI-Skript für „aufklappen“ geprüft — nicht machbar

Matthias wählte für das Innendisplay ein GUI-Skript (AppleScript/System Events gegen den Simulator). Auf diesem Mac (Xcode 27.1) scheitert das schon am Zielprogramm:
`Simulator.app` gibt es nicht mehr; die Simulatoren gehören zu `DeviceHub.app` (`com.apple.dt.Devices`, nur ein `DevicesTrampoline` plus Prozess `DeviceHub`).
Dieser Prozess hat für die Bedienungshilfen **kein Fenster und keine Menüleiste** (`count of windows` = 0, `menu bar 1` ungültig, auch nach `open`/`reopen`/`devices://`; per
Computer-Use ebenfalls keine Fenster). Ein Skript hätte nichts zum Anklicken. Mit anderer Xcode-Version oder einer sichtbaren Oberfläche wäre es neu zu bewerten.

**Gewählter Weg: manuell bereitstellen** (Spec 7, Regel 3). Ist das Duo gebootet **und aufgeklappt**, funktioniert alles weitere vollautomatisch:
`screenshots run --size iphone-duo-inner` nutzt das laufende Gerät (der Runner bootet und beendet nur Geräte, die er selbst gestartet hat), Ergebnis: 2853×2007 px quer, 9:41.
Dafür waren drei Korrekturen nötig, die jetzt im Code stecken:
1. `XCUIScreen.screenshot()` des Innendisplays liefert das hochformatige Panel unrotiert (Inhalt 90° gedreht); `shot()` zeichnet das `UIImage` mit seiner Ausrichtung neu, **nur** wenn sie nicht `.up` ist (anfangs: wenn Bild- und Bitmapformat sich widersprechen; seit Nachtrag 2 allgemeiner).
2. Der Runner dreht nur das Hauptdisplay (`XCUIDevice.orientation`); das aufgeklappte Duo zeigt das Innendisplay von sich aus quer.
3. Die Rohgröße wird mit einem Pixel Toleranz geprüft (Punktgröße 668,67 × 3 wird zu 2006 abgeschnitten).
In der Konfiguration gehört `"landscape": ["iphone-duo-inner"]` ins Target (Ausgabebild quer, 2853×2007; der Validator akzeptiert die gedrehte Größe).
Ist das Gerät zugeklappt, schlägt `shot()` fehl statt ein schwarzes Bild zu liefern (anfangs „The app is not running on display "primary-1" …“, seit Nachtrag 2 „The iPhone Duo is not opened flat …“).

## V1, Nachtrag 2: iPhone Duo in Tisch-Haltung (`iphone-duo-tabletop`, 2026-11-23)

Versuch mit einer Wegwerf-App (`dev.spike.hinge`), Xcode 27.1, Simulator „iPhone Duo“, iOS 27.1:

- Die Haltung lässt sich nur in DeviceHub einstellen (Voreinstellung „Tabletop“ oder Scharnier-Regler). `simctl` und `devicectl` können es nicht; nach `shutdown` ist sie weg.
- In Tisch-Haltung meldet `onHingeChange` `partiallyOpen 128°`. Die App bleibt auf dem Innendisplay (`primary-1`), das Außendisplay ist schwarz.
- Die App läuft **hochkant**: 669×951 pt, Rohbild 2007×2853 px (über `XCUIScreen` 2006×2852) – das ist der App-Store-Slot „iPhone Duo innen“ im Hochformat.
- Falz: `GeometryProxy.reservedRegions(kind: .division)` liefert einen aktiven Bereich mit frame 0,455 669×40 pt (waagerechtes Band in der Mitte). `ArrangementView { … } secondary: { … }.arrangementViewStyle(.split)` (iOS 27.1) teilt oben/unten genau dort. UIKit: `UIView.reservedRegions(kind: .division)`, `UIArrangementViewController` mit `UISplitArrangement`.
- Nach dem Umklappen braucht die App etwa 3 s, bis sie von quer auf hochkant gewechselt ist und der Falz stimmt. `shot()` wartet deshalb bis zu 5 s auf die passende Haltung.
- Die Haltung lässt sich nicht per Startargument vortäuschen, weil das System den Falz-Bereich liefert. Es geht nur mit echter Haltung.

Beim Ende-zu-Ende-Lauf (`Example/`, `screenshots run --size iphone-duo-tabletop`) zeigte sich zusätzlich:

- `XCUIScreen.screens[1].screenshot()` liefert das Innendisplay in Tisch-Haltung **um 180° gedreht** und meldet trotzdem `imageOrientation == .up`. `XCUIDevice.shared.orientation` ist `unknown`. `app.windows.firstMatch.screenshot()` ist ebenso gedreht, `app.screenshot()` zeigt das dunkle Außendisplay. `xcrun simctl io <udid> screenshot --display=primary-1` und DeviceHub zeigen die App dagegen aufrecht.
- Deshalb dreht `shot()` das Bild bei `SA2_POSE=tabletop` um 180°, solange XCTest `.up` meldet. Meldet ein späteres Xcode die Drehung als Ausrichtung, gilt wieder die allgemeine Regel (mit der Ausrichtung neu zeichnen). Sieht ein Tisch-Bild nach einem Xcode-Update kopfüber aus, ist das die Stelle (`ScreenshotTestCase.uprightPNG`).
- Gegenproben: `--size iphone-duo-inner` in Tisch-Haltung scheitert mit „The iPhone Duo is not opened flat (it is in tabletop pose …)“; `iphone-duo-inner` und `iphone-duo-tabletop` zusammen ohne Terminal brechen vor der Aufnahme mit dem Hinweis ab, beide Größen nacheinander laufen zu lassen.

Umsetzung: Größe `iphone-duo-tabletop` (Slot von `iphone-duo-inner`, gemeinsames Limit von 10 Bildern), Rahmenstil `tabletop3d` (Standard dort; Ansicht über `"tabletop": {"hingeAngle": 105, "yaw": -28, "pitch": 18}`), Haltungsprüfung in `shot()`, Pause zwischen zwei Haltungen in `screenshots run`.

## Nachtrag: Xcode 27.3 (2026-12-25)

Gemessen mit Xcode 27.3 (27C47), Simulator „iPhone Duo“, iOS 27.3. Überholt die Zeilen (b) und (c) oben:

- **Gelenk per Test:** `XCUIDevice.shared.hinge?.angle` (`XCUIHinge`, Bogenmaß, neu in Xcode 27.3) klappt den Simulator auf (`.pi`) und zu (`0`). Direkt nach dem Setzen liest man noch den alten Winkel; die Haltung bleibt nach dem Test bestehen und geht beim Herunterfahren verloren. `simctl` und `devicectl` können es weiterhin nicht.
- **Reihenfolge der Displays:** `XCUIScreen.screens[0]` ist jetzt das eingeschaltete Display. Ein Bild vom ausgeschalteten Display lässt den Test scheitern („Cannot screenshot inactive display“). Fenster und Display passen dadurch immer zusammen; die Haltungsprüfung liest deshalb zusätzlich den Gelenkwinkel.
- **Ausrichtung:** Aufgeklappt und aufrecht gehalten (`.portrait`) ist das Innendisplay quer (951×669 pt), bei `.landscapeLeft`/`.landscapeRight` hochkant.
- **Tisch-Haltung:** 128° allein genügt nicht: Aufrecht gehalten bleibt das Fenster quer, der Falz läuft senkrecht (`reservedRegions(kind: .division)` 455,0 40×669 pt, wie ein Buch). Zusammen mit `XCUIDevice.shared.orientation = .landscapeLeft` oder `.landscapeRight` steht der Duo auf dem Tisch: Fenster 669×951 pt, Falz 0,455 669×40 pt, also genau wie mit der Voreinstellung „Tabletop“ in DeviceHub. Die Reihenfolge von Winkel und Drehung ist egal, 90° geht ebenso; die App liest 126° bei gesetzten 128°.
- **Bildausrichtung in Tisch-Haltung:** `imageOrientation` stimmt jetzt (`.up` bei `.landscapeLeft`, `.down` bei `.landscapeRight`). Die 180°-Drehung in `uprightPNG` gilt deshalb nur noch für ältere Xcode-Versionen.
- **SDK-Erkennung:** `canImport(XCUIAutomation, _version: 25517)`; 25517 ist die Modulversion aus Xcode 27.3.
