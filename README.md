<p align="center">
  <img src="docs/panel.png" width="300" alt="Night Mode panel for Mac: a big on/off button and two sliders that dim the MacBook screen and keyboard backlight below the minimum">
</p>

<h1 align="center">Night Mode: make your MacBook darker than the lowest brightness</h1>

<p align="center">
  <b>Screen too bright at the lowest setting? Keyboard backlight too bright in the dark?</b><br>
  One button in the menu bar takes both below the macOS minimum, for the last hour before sleep.
</p>

<p align="center">
  <a href="https://github.com/donsamoylov/macbook-night-mode/releases/latest/download/NightMode.zip"><img src="https://img.shields.io/github/v/release/donsamoylov/macbook-night-mode?label=Download%20for%20Mac&style=for-the-badge&labelColor=5856d6&color=6f6ee8" alt="Download Night Mode for Mac"></a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-tested%20on%2027-141b2e" alt="Tested on macOS 27">
  <img src="https://img.shields.io/badge/Apple%20Silicon-MacBook-141b2e" alt="For Apple Silicon MacBooks">
  <img src="https://img.shields.io/badge/license-MIT-141b2e" alt="MIT license">
</p>

<p align="center"><a href="#по-русски">По-русски</a></p>

---

At night the lowest brightness on a MacBook is still too bright. One more press of the brightness key turns the backlight off and leaves a black screen, and macOS has nothing in between. The keyboard has the same problem: its lowest step is too bright in a dark room, and the only step below it is off.

**Night Mode** adds the missing range. Click the moon in the menu bar, press the big button, and the screen and keyboard drop below their minimum. Press it again and everything returns to where it was.

## Features

- **Dim the screen below minimum brightness.** Down to −80% from the system minimum, with the backlight still on.
- **Dim the keyboard backlight below the lowest setting.** Down to −90%, held steady at the level you pick.
- **One big on/off button.** Click the moon icon in the menu bar to open the panel.
- **Starts at your levels.** Turning the mode on goes to −50% for the screen and −90% for the keyboard. Drag the markers under the sliders to change those levels.
- **Everything comes back.** Turning the mode off restores your previous screen and keyboard brightness and automatic keyboard brightness.
- **One continuous brightness range.** While the mode is on, the brightness keys carry on below the system minimum instead of switching the screen off, and back up past it. This needs Accessibility access, which the panel asks for.
- **Runs on a schedule.** Turns itself off at 8:00, and can turn itself on in the evening. Set the times in the panel, or switch either one to manual.
- **Sleep timer.** With the mode on, press Play and after 15 minutes, or any time from 5 minutes to 2 hours, your players stop. Ten minutes later the Mac shows the login screen and the display turns off.
- **Always there.** Starts at login, lives in the menu bar, no Dock icon.
- **Nothing leaves your Mac.** No network code, no account, no analytics.

## Install

You need a MacBook with Apple Silicon.

1. [Download NightMode.zip](https://github.com/donsamoylov/macbook-night-mode/releases/latest/download/NightMode.zip) and unzip it.
2. Move **Night Mode** to your Applications folder.
3. Open it. The first time, macOS says it can't verify the developer, because Night Mode isn't notarized by Apple. Click **Done**, open **System Settings ▸ Privacy & Security**, scroll down and click **Open Anyway**. Or run once:
   ```bash
   xattr -dr com.apple.quarantine "/Applications/Night Mode.app"
   ```
4. Look for the moon in the menu bar. If the menu bar is full, it can hide behind the notch.

From then on it starts at login and comes back after a crash. macOS may show a notice about a new background item. To stop it starting at login, turn it off in **System Settings ▸ General ▸ Login Items**.

### Build from source

You need the Xcode Command Line Tools (not full Xcode):

```bash
xcode-select --install
```

```bash
git clone https://github.com/donsamoylov/macbook-night-mode.git
```

```bash
cd macbook-night-mode && ./build.sh --install
```

This puts the app in `~/Applications/Night Mode.app` and starts it. No admin password is needed.

## How to use

1. Click the moon in the menu bar.
2. Press the big button.
3. Drag the sliders or press F1 and F2. Each slider covers the whole range: system brightness on the right, the night range on the left, the system minimum between them. The night range is available only while the mode is on.

**Quit** keeps the app closed until your next login.

Set the levels in the room where you will use them. The triangle under each slider is the level the mode turns on at, −50% for the screen and −90% for the keyboard. Drag it to change it. The screen slider lowers the signal, not the light directly, so −50% is only about a fifth of the light at the minimum (an estimate for gamma 2.2), and that looks black in a lit room.

**F1 and F2.** Click **Allow** in the panel and turn on Night Mode under Accessibility in System Settings. While the mode is on, F1 from the system minimum goes into the night range in 10% steps, and F2 comes back up and on into the system range. Without this access macOS switches the backlight off for about half a second each time you press F1 at the minimum. The app has no developer certificate, so access does not carry over to a new version: the switch in System Settings stays on, but the panel shows the warning again. Click **Allow** once more and turn the switch on, the button replaces the old entry.

**Schedule.** By default the mode turns off at 8:00 and turns on only by hand. Both are set at the bottom of the panel. If the Mac was asleep at that time, the change happens when it wakes up. Turning the mode on or off by hand works as usual until the next scheduled time.

**Sleep timer.** The timer is inside the big button and appears while the mode is on. Set the minutes with its slider and press Play. The slider turns into a progress bar, and Stop cancels the timer. When the time runs out, playback pauses, and for a few seconds Night Mode repeats the command so nothing starts again. Ten minutes later the Mac locks and the display turns off, even if another app keeps it awake. In those ten minutes Play starts the timer again and Stop cancels the lock. Turning the mode off cancels the timer. macOS lets an app pause only the current player, the one the Play key controls, including a video in a browser. Music, TV, Spotify, QuickTime Player and VLC are also paused when they are not the current one: the first time, macOS asks to let Night Mode control each of them. If two browsers or tabs play at once, only the current one pauses.

The big button turns the mode off. From the night range it restores the brightness you had before. If you have already moved up into the system range, the brightness stays where it is.

While the mode is on, the keyboard still goes dark after the inactivity delay set in macOS and comes back to the same level when you touch the Mac.

## Questions

### How do I make my MacBook screen darker than the lowest brightness?

macOS stops at the bottom step of the brightness keys, and below it the backlight goes off completely. Night Mode keeps the backlight on that bottom step and lowers the display output through the gamma table, so the picture gets darker and stays visible.

### How do I dim the MacBook keyboard backlight below the lowest setting?

macOS clamps any non-zero keyboard brightness to a floor, but its fades pass through the lower levels on the way to zero. Night Mode starts a fade down, reads the real level and holds it at your chosen point with slow fades. The method comes from [Lowlight](https://github.com/Isaac-Harper/lowlight).

### Isn't that what Night Shift does?

No. Night Shift and True Tone change the color of the screen, not the amount of light, and they don't touch the keyboard.

### How is it different from Lowlight or BetterDisplay?

Lowlight handles the keyboard and BetterDisplay handles displays. Night Mode does both together with one button and does nothing else. Quit Lowlight while using it, since both drive the same backlight.

### Is it safe?

Nothing is written to firmware or color profiles. The gamma change lasts only while the app runs, so if it crashes the display output returns to normal by itself. The backlight then stays at the minimum until you change it.

Other apps that change the gamma table will conflict with Night Mode, which reapplies its value every second.

### Will it work on my Mac?

It has been tested on one machine: a MacBook Pro with M5 Pro on macOS 27. The build targets Apple Silicon and macOS 14 or later, but older systems and other models are untested, and there is no Intel build. It relies on private macOS APIs, so a system update can break it. If it fails on your Mac, please [open an issue](https://github.com/donsamoylov/macbook-night-mode/issues) with your model and macOS version.

### Does it work with external monitors?

The gamma dimming applies to every connected display, and the backlight control only to the built-in one. External monitors have not been tested.

## How it works

- **Screen.** Private `DisplayServicesSetBrightness` holds the built-in panel at 1/16, the bottom step of the brightness keys. On the tested panel that is about 1 nit, and 0 means the backlight is off. `CGSetDisplayTransferByFormula` lowers the output further. Both are checked four times a second. A change of at least half a key step right after a touch counts as yours and moves the slider. Anything else, such as automatic brightness, is put back.
- **Keyboard.** `KeyboardBrightnessClient` from the private CoreBrightness framework runs the fades, and the live level comes from `kbd-backlight` in the IORegistry. Automatic keyboard brightness and idle dimming are paused during the hold and resumed afterwards. If macOS starts idle dimming in the middle of a fade, the backlight can get stuck and ignore every command until idle dimming is suspended again, so the hold re-checks this on every step and dims the backlight itself after the same inactivity delay.
- **Keys.** With Accessibility access an event tap takes F1 and F2 for as long as the mode is on, in both ranges, and Night Mode makes every step itself. macOS applies its own steps late and repeats them until it sees the key released, so sharing the keys with it can drive the backlight to zero. The macOS brightness indicator does not appear while the mode is on. Without access, Night Mode watches the brightness values instead.

It is about 2,000 lines of Swift with no dependencies.

## Uninstall

Turn the mode off and press **Quit** in the panel, then run these two commands. The first one may report an error if you haven't logged in again since installing, and that's fine.

```bash
launchctl bootout gui/$UID/io.github.donsamoylov.nightmode
```

```bash
rm ~/Library/LaunchAgents/io.github.donsamoylov.nightmode.plist
```

Then move **Night Mode** to the Trash.

## Credits

- The keyboard method and parts of its code come from [Lowlight](https://github.com/Isaac-Harper/lowlight) by Isaac Harper (MIT).
- The moon icon is `bedtime` from [Google Material Symbols](https://fonts.google.com/icons) (Apache 2.0).

See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). Night Mode is an independent project, not affiliated with Apple.

## License

[MIT](LICENSE)

## По-русски

### Экран MacBook слишком яркий даже на минимальной яркости? Подсветка клавиатуры мешает в темноте?

Ночью минимальная яркость MacBook все равно слишком высокая. Следующее нажатие клавиши выключает подсветку совсем, и экран становится черным, а между этими шагами в macOS ничего нет. С клавиатурой то же самое: нижний шаг подсветки в темной комнате слишком яркий, а ниже только выключено.

**Night Mode** добавляет недостающий диапазон. Нажмите на луну в верхнем меню, потом на большую кнопку, и экран с подсветкой клавиатуры уйдут ниже минимума. Еще одно нажатие вернет все как было.

- **Экран темнее минимальной яркости:** до −80% от системного минимума, подсветка остается включенной.
- **Подсветка клавиатуры ниже минимума:** до −90%.
- **Уровни при включении:** экран −50%, клавиатура −90%. Метки под бегунками можно перетащить.
- **Единая шкала яркости:** при включенном режиме F1 с системного минимума уходит ниже него, а F2 возвращается обратно и дальше. Нужно разрешение «Универсальный доступ», панель его просит.
- **Расписание:** само выключается в 8:00, вечером может само включаться. Время задается в панели, любой из двух пунктов можно оставить ручным.
- **Таймер сна:** при включенном режиме нажмите Play внутри большой кнопки, и через 15 минут музыка и видео остановятся. Еще через 10 минут Mac покажет экран входа и погасит дисплей, если не запустить таймер снова. Время меняется бегунком, от 5 минут до 2 часов.
- **Всегда под рукой:** запускается при входе в систему, живет в верхнем меню, значка в Dock нет.
- **Без сети:** ни учетной записи, ни аналитики.

**Установка.** [Скачайте NightMode.zip](https://github.com/donsamoylov/macbook-night-mode/releases/latest/download/NightMode.zip), распакуйте, перенесите приложение в папку «Программы» и откройте. Приложение не заверено у Apple, поэтому при первом запуске macOS скажет, что не может проверить разработчика. Откройте **Системные настройки ▸ Конфиденциальность и безопасность**, прокрутите вниз и нажмите **Все равно открыть**. Или выполните один раз:

```bash
xattr -dr com.apple.quarantine "/Applications/Night Mode.app"
```

Интерфейс на английском. Нужен MacBook на Apple Silicon. Проверено на MacBook Pro с M5 Pro и macOS 27, на других моделях не проверялось. Приложение использует закрытые API macOS, поэтому обновление системы может его сломать.
