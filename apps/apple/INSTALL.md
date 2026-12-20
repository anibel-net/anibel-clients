# Як усталяваць Anibel.Net

| Прылада | Мінімальная версія | Спосаб усталявання |
|---|---|---|
| iPhone або iPad | iOS або iPadOS 17 | Зборка ў Xcode або падпісаны файл IPA для iOS |
| Apple TV | tvOS 17 | Зборка ў Xcode або падпісаны файл IPA для tvOS |
| Mac | macOS 14 | DMG або ZIP для Apple silicon і Intel |

Для iPhone і Apple TV раім **Xcode на Mac**. Ён падпіша і ўсталюе праграму.
Спампоўваць IPA для гэтага не трэба.

## Дзе ўзяць гатовыя зборкі

Адкрыйце [выпускі Anibel.Net для Apple](https://github.com/anibel-net/anibel-clients/releases?q=apple-v).
У спісе **Assets** выберыце файл для сваёй прылады. Уваходзіць у GitHub не трэба.

- Для iPhone і iPad выберыце файл `*-ios-unsigned.ipa`.
- Для Apple TV выберыце файл `*-tvos-unsigned.ipa`.
- Для Mac з чыпам Apple (M1, M2 ці навейшым) выберыце `*-macOS-arm64.dmg` або `*-macOS-arm64.zip`.
- Для Mac з працэсарам Intel выберыце `*-macOS-x86_64.dmg` або `*-macOS-x86_64.zip`.

Каб даведацца, які ў вас Mac, адкрыйце ** → Пра гэты Mac**.
У выпуску 0.1.0 таксама ёсць універсальная зборка для абодвух тыпаў Mac.
Для асобных зборак Mac у гэтым выпуску выкарыстоўвайце файл `SHA256SUMS-macOS` замест `SHA256SUMS`.

Для праверкі спампуйце таксама `SHA256SUMS` і пакладзіце яго побач з файлам.
У Тэрмінале адкрыйце гэтую папку і выканайце `shasum -a 256 -c --ignore-missing SHA256SUMS`.
Пераканайцеся, што побач з назвай патрэбнага файла ёсць `OK`.

Тэставыя зборкі з галіны `main` ёсць у [GitHub Actions](https://github.com/anibel-net/anibel-clients/actions/workflows/apple.yml).
Увайдзіце ў GitHub, адкрыйце паспяховую зборку, спампуйце архіў сваёй
платформы з раздзела **Artifacts** і распакуйце яго. Тэставыя зборкі
захоўваюцца 14 дзён. Гэтае абмежаванне не датычыцца апублікаваных выпускаў.

## Mac

Адкрыйце файл `.dmg` і перацягніце **Anibel.Net** у **Applications**.
Калі выбралі `.zip`, распакуйце яго і перанясіце праграму ў тую ж папку.
Адкрыйце праграму з **Applications**.

Зборка мае лакальны подпіс без натарызацыі Apple. Калі macOS не можа
праверыць распрацоўшчыка, спачатку праверце крыніцу файла.
Толькі калі давяраеце ёй, скарыстайцеся **System Settings → Privacy & Security →
Open Anyway** для Anibel.Net. [Інструкцыя Apple](https://support.apple.com/en-us/102445).

Налады адкрываюцца спалучэннем **⌘,**. Для ўваходу націсніце значок уліковага
запісу ўнізе бакавой панэлі. Відэа адкрываецца ў асобным акне. Прабел
прыпыняе і працягвае прагляд, стрэлкі ўлева і ўправа перамотваюць на
10 секунд. Для поўнаэкраннага рэжыму націсніце **F** або двойчы пстрыкніце
па відэа. Націсніце **⌘W**, каб закрыць акно.

## iPhone і Apple TV праз Xcode

### 1. Падрыхтуйце Mac

Усталюйце Xcode 27 або навейшы. Запусціце яго, завяршыце наладу і
ўсталюйце падтрымку патрэбнай платформы ў **Settings → Components**.
У **Settings → Apple Accounts** дадайце свой уліковы запіс Apple.
Усталюйце [Rust праз rustup](https://rustup.rs/). Затым у Тэрмінале выканайце

```sh
git clone https://github.com/anibel-net/anibel-clients.git
cd anibel-clients
rustup toolchain install --no-self-update
bash scripts/apple.sh prepare
```

Дадайце мэту Rust для сваёй прылады. Для iPhone і iPad выканайце
`rustup target add aarch64-apple-ios`, для Apple TV —
`rustup target add aarch64-apple-tvos`.

### 2. Падключыце прыладу

**Apple TV.** Падключыце Mac і Apple TV да адной лакальнай сеткі.
На тэлевізары адкрыйце **Settings → Remotes and Devices → Remote App and Devices**
і пакіньце гэты экран адкрытым. На Mac адкрыйце **Device Hub → File →
Pair Nearby Device…**. Выберыце **Apple TV**, назву сваёй прылады і **Next**.
Увядзіце на Mac аднаразовы код з экрана тэлевізара. Адной сувязі праз
AirPlay недастаткова. [Спалучэнне прылад у Device Hub](https://developer.apple.com/documentation/xcode/managing-your-simulated-and-physical-devices-in-device-hub).

**iPhone або iPad.** Падключыце прыладу кабелем, разблакуйце яе і пацвердзіце
давер да Mac. Калі Xcode папросіць, уключыце **Settings → Privacy & Security →
Developer Mode**. Перазапусціце прыладу і пацвердзіце выбар.
[Інструкцыя Apple пра рэжым распрацоўшчыка](https://developer.apple.com/documentation/xcode/enabling-developer-mode-on-a-device).

### 3. Падпішыце і запусціце праграму

1. Стварыце `apps/apple/Config/Local.xcconfig`. Замяніце абодва значэнні
   ніжэй на ідэнтыфікатар сваёй каманды Apple і ўнікальны ідэнтыфікатар
   праграмы. Git ігнаруе гэты файл.

   ```xcconfig
   DEVELOPMENT_TEAM = YOUR_TEAM_ID
   ANIBEL_BUNDLE_ID = net.anibel.local.yourname
   ```

   Калі не ведаеце ідэнтыфікатар каманды, прапусціце радок `DEVELOPMENT_TEAM`.
   На наступным кроку выберыце каманду ў Xcode для **Anibel**, а для Apple TV
   таксама для **TopShelf**. Для бясплатнага ўліковага запісу выберыце **Personal Team**.

2. Адкрыйце `apps/apple/Anibel.xcodeproj`, выберыце схему **Anibel** і сваю
   фізічную прыладу. Праверце каманду ў **Signing & Capabilities**.
   Для Apple TV праект сам дадасць `.TopShelf` да ідэнтыфікатара пашырэння.
3. Націсніце **⌘R**. Xcode падпіша, усталюе і адкрые Anibel.Net.
   Каб бачыць навінкі на галоўным экране Apple TV, перамясціце праграму
   ў верхні радок і вылучыце яе пультам.

Замест крокаў 2 і 3 можна ўсталяваць праграму з кораня рэпазіторыя.
У спісе знайдзіце сваю прыладу і падстаўце яе UDID замест `DEVICE_ID`.

```sh
xcrun devicectl list devices
bash scripts/apple.sh install DEVICE_ID -allowProvisioningUpdates -allowProvisioningDeviceRegistration
```

Калі пры першай зборцы Xcode стварыў профіль, але паведамляе пра адсутны
файл `.mobileprovision`, паўтарыце `bash scripts/apple.sh install DEVICE_ID`.

## Усталяванне з IPA

Файлы `*-ios-unsigned.ipa` і `*-tvos-unsigned.ipa` **не падпісаныя**.
Выберыце файл для сваёй платформы. Падпісваць яго трэба на сваім камп’ютары.

Калі карыстаецеся [Sideloadly](https://sideloadly.io/), падключыце прыладу,
выберыце яе ў праграме і перацягніце адпаведны IPA у акно. Пакіньце
пашырэнні ўключанымі, выберыце ўліковы запіс для подпісу і націсніце
**Start**. Гэта старонняя праграма. Гэты спосаб для Anibel.Net пакуль не правяралі.

На Apple TV патрэбныя подпісы і для праграмы, і для `PlugIns/TopShelf.appex`.
Калі інструмент выдаляе пашырэнне або не можа падпісаць яго, скарыстайцеся Xcode.

## Абнаўленне

Захоўвайце тую ж каманду і той жа ідэнтыфікатар праграмы. Усталёўвайце
новую версію паверх папярэдняй. Для зборкі з кода выканайце
`git pull --ff-only`, затым `bash scripts/apple.sh prepare` і паўтарыце ўсталяванне.
На Mac закрыйце праграму і замяніце яе ў **Applications**.

Профіль бясплатнай [Personal Team](https://developer.apple.com/help/account/basics/about-your-developer-account)
дзейнічае 7 дзён. Для падаўжэння зноў падпішыце і ўсталюйце праграму.
Для іншых каманд тэрмін залежыць ад профілю.
