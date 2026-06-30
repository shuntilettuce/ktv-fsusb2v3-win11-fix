# KTV-FSUSB2/V3 (IT9175) を Windows 11 + TVTest で動かす

KEIAN **KTV-FSUSB2/V3**（およびITE **IT9175**チップを積んだ同系統のDigiBest製ISDB-Tチューナー）を、最新のWindows 11上でTVTestを使って視聴するための手順とファイル一式です。

> [!NOTE]
> 検証に使った実機は、本作業の最終段階で物理破損（基板破断）しました。**ソフトウェア面のセットアップ自体は実機で映像・音声の再生まで確認済み**です。個体差・経年劣化による不調は別問題としてご了承ください。

## 想定する症状

- TVTestで「**BonDriverの初期化ができません**」と出てチューナーが開けない
- デバイスマネージャーで「ISDB-T 2045」「DigiBest ISDB-T IT9175 BDA Device」が認識されているのに動かない
- Windows 10では動いていたのにWindows 11にしたら（あるいはWindows 11を新規セットアップしたら）動かなくなった
- イベントビューアーに `STATUS_INVALID_IMAGE_HASH (0xC0000428)` や、デバイスマネージャーに **コード52**（ドライバーのデジタル署名を検証できません）が出る

## 何が起きているか

1. **KTV-FSUSB2/V3 にはハード違いの個体がある。** 古い情報の多くは eMPIA **EM2874** チップ＋`BonDriver_FSUSB2N`を前提にしていますが、`/V3`の中には ITE **IT9175** チップを積んだ個体があります（デバイスマネージャー上で「DigiBest ISDB-T IT9175 BDA Device」と表示されるのがこのタイプ）。`BonDriver_FSUSB2N`は別チップ用なので、これだと一生動きません。
2. 公式ドライバ（Keianの`digibest_2j10.zip`内 `IT9175BDA.sys`）は **2015年に署名されたもの**で、最近のWindows 11ビルドはこの署名を無効と判定します（コード52 / `STATUS_INVALID_IMAGE_HASH`）。これがWin10では動いてWin11では動かない理由です。
3. ドライバ自体を直しても、**TVTest向けのDirectShow/BDAフィルタとしての登録**（インターフェース登録）は別問題としてつまずきます。
4. この個体は標準BDAではなく、独自プロトコル拡張（`IBdaSpecials2b5`）を使うため、`BonDriver_BDA`単体ではなく専用の **BDASpecialプラグイン (`IT35.dll`)** が必要です。
5. 内蔵B-CASカードリーダーを使うには、`IT35.dll`と同梱の `WinSCard.dll` を仕込む必要があります（標準の`winscard.dll`をTVTestのフォルダ内で差し替えることで、内蔵リーダーをPC/SC経由で使えるようにする仕組み）。

## 必要なもの

- [TVTest](https://github.com/DBCTRADO/TVTest)（32bit版を推奨。BonDriverのbit数を合わせること）
- Keian公式ドライバ一式 `digibest_2j10.zip`（公式配布は終了済み。[Wayback Machine](https://web.archive.org/) や検索で見つかる場合があります。中身は `Driver/setup.exe` と `Software/setup.exe`）
- [BonDriver_BDA改 (radi-sh版、20190202以降)](https://github.com/radi-sh/BonDriver_BDA/releases)
- [BDASpecial-IT35 (radi-sh版、Digibest系チューナー用)](https://github.com/radi-sh/BDASpecial-IT35/releases)

## 手順

### 1. 公式ドライバをインストール

`digibest_2j10.zip` 内の `Driver\setup.exe` を実行。続けて `Software\setup.exe`（DigiBestTVアプリ本体）もインストールしてください。**Software側のインストールも必須**です — BDAフィルタとして正しくPnP登録されるために必要な処理が、Driverのインストールだけでは行われないことがあります。

### 2. テスト署名モードを有効化 + セキュアブート無効化

管理者権限のコマンドプロンプト/PowerShellで:

```
bcdedit /set testsigning on
```

続けてBIOS/UEFI設定で **セキュアブートを無効化**し、再起動してください。（テスト署名モードはセキュアブートが有効だと機能しません）

### 3. ドライバの署名を直す

`scripts/fix-it9175bda-signing.ps1` を**管理者PowerShell**で実行してください。

```powershell
powershell -ExecutionPolicy Bypass -File ".\scripts\fix-it9175bda-signing.ps1"
```

このスクリプトは:
- ローカル限定の自己署名証明書を作成・信頼
- `IT9175BDA.sys` をその証明書で再署名
- `pnputil` で正式にドライバパッケージを入れ直す（保護されたDriverStoreを直接書き換えるとTrustedInstaller権限エラーになるため、正規の方法で再登録）
- デバイスを再認識させ、BDAチューナーとしてのインターフェース登録（`{71985F48-1CA1-11d3-9CC8-00C04F7971E0}`）ができているか確認

デバイスマネージャーで「DigiBest ISDB-T IT9175 BDA Device」が **正常（コードなし）** になっていればOKです。

> 再起動するとDriverStoreの元の（未署名の）ファイルに巻き戻ることがあります。その場合はもう一度このスクリプトを実行してください。

### 4. BonDriver_BDA + IT35 + WinSCard を配置

TVTestのフォルダ（`TVTest.exe`があるフォルダ。32bit版なら`TVTest_32bit`）に、以下を配置:

| 入手元 | ファイル | 配置先ファイル名 |
|---|---|---|
| BonDriver_BDA改 `x86/Release/BonDriver_BDA.dll` | BonDriver本体 | `BonDriver_IT9175.dll`（`BonDriver_`で始まれば名前は何でも可） |
| BDASpecial-IT35 `x86/Release/IT35.dll` | BDASpecialプラグイン | `IT35.dll`（リネーム不要） |
| BDASpecial-IT35 `x86/Release/WinSCard.dll` | 内蔵カードリーダー用 | `WinSCard.dll`（リネーム不要・**TVTest.exeと同じフォルダ**に） |
| このリポジトリ `ini/BonDriver_IT9175.ini` | BonDriver設定 | `BonDriver_IT9175.ini`（dllと同名にする） |
| このリポジトリ `ini/WinSCard.ini` | カードリーダー設定 | `WinSCard.ini` |

`ini/BonDriver_IT9175.ini` の `FriendlyName0="DigiBest"` と `ini/WinSCard.ini` の `TunerFriendlyName="DigiBest ISDB-T IT9175 BDA Filter"` は、この個体がDirectShowに登録する実際のフィルタ名（`DigiBest ISDB-T IT9175 BDA Filter`）に合わせてあります。他の個体・別ドライババージョンでは名前が変わる可能性があるため、合わない場合は実際の名前に書き換えてください。

### 5. TVTestで選局

1. `TVTest.exe` を起動
2. 右クリック →「チューナー」→ **BonDriver_IT9175** を選択
3. 右クリック →「チャンネル」→「チャンネルスキャン」で地デジをスキャン
4. B-CASカードはチューナー本体のスロットに挿しておけば、`WinSCard.dll`経由で自動的に使われます（TVTest側での追加設定は不要）

## うまくいかない場合のチェックリスト

- **「BonDriverの初期化ができません」が出る** → ステップ3のデバイスマネージャー確認（コード52が出ていないか）。再起動直後はDriverStoreが巻き戻っている可能性があるのでスクリプトを再実行。
- **チャンネルスキャンで数局しか見つからない / 映像が出ない・コマ落ちが酷い** → ソフトの問題ではなく、**アンテナ接続不良 or チューナーのRF受信性能劣化**を疑ってください。アンテナケーブルがしっかり奥まで挿さっているか確認し、他の受信機器でも同じアンテナで正常に映るか比較してください。

## 謝辞

- [radi-sh/BonDriver_BDA](https://github.com/radi-sh/BonDriver_BDA)
- [radi-sh/BDASpecial-IT35](https://github.com/radi-sh/BDASpecial-IT35)
- [DBCTRADO/TVTest](https://github.com/DBCTRADO/TVTest)
- Keian（恵安株式会社）公式ドライバ配布

## ライセンス / 免責

このリポジトリのスクリプト・iniファイルはMIT Licenseとします。本手順の実行による機器の故障・データ損失等について作者は責任を負いません。テスト署名モード・セキュアブート無効化はシステムのセキュリティ設定を変更する操作です。内容を理解した上で自己責任で行ってください。
