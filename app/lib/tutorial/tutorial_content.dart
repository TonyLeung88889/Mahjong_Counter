/// 完整教學：覆蓋免費同 Premium 主要功能（唔包管理員後台）。
library;

class TutorialPage {
  const TutorialPage({
    required this.icon,
    required this.title,
    required this.body,
  });

  final String icon;
  final String title;
  final String body;
}

/// App 顯示版本號（同 pubspec.yaml 同步）。
const appVersionLabel = 'v1.0.53+65';

const tutorialPages = <TutorialPage>[
  TutorialPage(
    icon: 'waving_hand',
    title: '歡迎使用麻雀發燒友',
    body: '私人聚會記分：記流水、一鍵找數、長期睇清楚邊個喺邊個圈子贏你／輸你。\n'
        'App 唔經手錢，找數只係建議邊個轉邊個。\n'
        '可以撳「跳過」即刻打牌；之後主頁右上「教學」隨時重睇。',
  ),
  TutorialPage(
    icon: 'home',
    title: '主頁一覽',
    body: '• 右下「開枱」：開新牌局\n'
        '• 右上「教學」：重睇本教學\n'
        '• 錢包掣：好友對帳（長期輸贏）\n'
        '• 頭像：個人檔／帳號／訂閱\n'
        '• 同步狀態：有登入時顯示未上傳／離線；撳可手動同步\n'
        '• 牌局列表：進行中／已找數；左掃或刪除掣可刪（會排隊通知伺服器）',
  ),
  TutorialPage(
    icon: 'add_circle',
    title: '開枱：玩法同規則',
    body: '撳「開枱」→ 可用「快捷玩法」一撳套用（個人星標、圈子預設 bookmark、圈子共享 groups、同內建）。\n'
        '揀港式或跑馬仔；設封頂／注碼馬數等。可選「圈子」。長按個人快捷可改內容並儲存；有圈子時可「加入圈子」分享當前規則。\n'
        '設定好就「開始記分」。',
  ),
  TutorialPage(
    icon: 'style',
    title: '德州撲克',
    body: '主頁「開枱」再揀「德州」（同清章／跑馬仔一樣揀模式；共用好友／圈子）。\n'
        '• 有籌碼：設買入籌碼同金額（起始＝1 份）；再買入填籌碼或金額會自動換算；散場記入最終籌碼計淨額。\n'
        '• 無籌碼：逐手行動（Fold／Check／Call／Bet／Raise／All-in）、side pot、多人平均分池；只有枱主揀贏家；兩手之間可 Stand Up／Rejoin。\n'
        '個人檔可用「德州」篩場淨額戰績。',
  ),
  TutorialPage(
    icon: 'event_seat',
    title: '座位：東南西北同「自己」',
    body: '四個位對應東南西北。標咗「自己」嗰個係你——對帳、統計、同步都跟住呢個身份。\n'
        '可以揀本機通訊錄玩家，或者（Premium）加好友上枱。\n'
        '開局後仍可用「換人」中途入替。',
  ),
  TutorialPage(
    icon: 'edit_note',
    title: '牌枱記分',
    body: '枱主可以：\n'
        '•「食糊」：記入銃／自摸／番數\n'
        '•「流局」：呢鋪冇人糊\n'
        '•「槓／豬」：槓同追豬等額外事件\n'
        '•「換人」：中途換座位上嘅人\n'
        '• 還原：撤銷最近一鋪（已找數就鎖死唔改）\n'
        '朋友連線旁觀時係唯讀：睇到比數同流水，但唔可以改。',
  ),
  TutorialPage(
    icon: 'receipt_long',
    title: '流水',
    body: '牌枱入面可以睇「全部流水」：每一鋪邊個贏輸幾多、食糊／出銃／自摸次數。\n'
        '方便散場對數；找數前建議先掃一眼流水。',
  ),
  TutorialPage(
    icon: 'payments',
    title: '找數',
    body: '散場撳「找數」→ 睇各人場淨額同「精簡轉帳」（最少筆數）。\n'
        '確認前可調整金額：全部÷2／÷5／÷10，或設上限（等比縮放最大贏家），再「確認調整並找數寫入對帳」。\n'
        '確認後牌局鎖定；可複製找數字句貼去 WhatsApp。Premium 登入後會上傳完場（要先確認找數）。',
  ),
  TutorialPage(
    icon: 'balance',
    title: '對帳點樣計',
    body: '「總共輸給你／贏你」係用每一場嘅淨額比例分拆，唔係逐鋪流水互轉。\n'
        '贏家之間唔互轉；輸家按各贏家佔總贏嘅比例分——金額可有 2 位小數。\n'
        '好友檔／對帳頁有「？」解釋。刪好友唔會清掉歷史對帳數字。',
  ),
  TutorialPage(
    icon: 'bar_chart',
    title: '統計同打法風格',
    body: '• 牌枱選單「統計」：呢場勝負、食糊／銃／摸\n'
        '• 個人檔／牌友檔：雀魂風「打法風格」——攻防、最近走势、一位／二位率、勝率、賺蝕、平均贏輸、自摸率、出銃率、連莊率；用「全部／清章／跑馬仔／德州」分模式計\n'
        '• 錢包「好友對帳」：同每個人嘅長期淨額（可按圈子睇）',
  ),
  TutorialPage(
    icon: 'manage_accounts',
    title: '帳號、Email、設定',
    body: '頭像 → 個人檔 →「帳號」：登入／註冊（Email 為主）、電郵驗證、改顯示名、登出、刪除帳號。\n'
        '網頁版（/app）通常要先登入先用；手機 App 可以本機先打，之後先登入同步。\n'
        '訂閱／解鎖 Premium 亦喺帳號或個人檔相關入口。',
  ),
  TutorialPage(
    icon: 'workspace_premium',
    title: '免費同 Premium',
    body: '免費：開枱、記分、流水、找數、本機統計、個人檔、刪牌局。\n'
        'Premium：好友、即時同步進行中牌局、雲端存舊局、另一部機／網頁睇返歷史、推薦好友等。\n'
        '未開 Premium 時，主頁朋友相關區塊會收埋，唔會阻住本機打牌。',
  ),
  TutorialPage(
    icon: 'group',
    title: 'Premium：好友',
    body: '個人檔 →「好友」（或相關入口）→「加好友」：用用戶名搜尋、送邀請、對方接受。\n'
        '系統可能推薦共同朋友。每個個人檔（自己／牌友／圈子成員）都可以睇打法風格；若未係好友會顯示「加好友」。\n'
        '好友檔可以睇對戰紀錄同對帳；選單可「刪除好友」（soft-delete，對方唔會收到通知，對帳保留）。之後可以再邀請。',
  ),
  TutorialPage(
    icon: 'sensors',
    title: 'Premium：即時牌局同旁觀',
    body: '主頁「朋友記緊」會列出進行中、你有份嘅牌局（自動刷新）。\n'
        '你係枱主：繼續記分。你唔係枱主：入去唯讀旁觀（同枱主一樣睇比數／流水／統計）。\n'
        '選單「轉讓枱主」可交俾另一個有連帳號嘅參與者接手記分。',
  ),
  TutorialPage(
    icon: 'cloud_sync',
    title: '同步同另一部機',
    body: '登入 Premium 後：進行中同已找數都會上傳；換機登入會拉返你開過／有份嘅局到主頁。\n'
        '離線照打，連返線就排隊上傳。主頁同步晶片顯示未上傳數量。\n'
        '伺服器刪咗嘅局，本機會收到通知並退返主頁。',
  ),
  TutorialPage(
    icon: 'folder_shared',
    title: '圈子（我的圈子）',
    body: '開枱可選圈子；對帳可按圈子分開睇。\n'
        '好友頁「我的圈子」：揀一個圈子後會見到有圖示同文字嘅掣——聊天、戰績、共享快捷；擁有者另有預設玩法／改圖／改名／刪除。\n'
        '臨時局可以唔入群。',
  ),
  TutorialPage(
    icon: 'chat',
    title: '圈子聊天同戰績',
    body: '「聊天」：圈子成員互傳訊息（要 Premium＋已驗證電郵）。\n'
        '「戰績」：每個成員喺呢個圈子「全部已找數局」嘅場淨額合計（例如 +\$120／-\$80），同對帳一樣用場單位，唔係單鋪流水。',
  ),
  TutorialPage(
    icon: 'playlist_add_check',
    title: '共享快捷 ≠ 預設玩法',
    body: '「預設玩法」：只有擁有者設定，開枱揀呢個圈子時自動帶出嗰套規則。\n'
        '「共享快捷」：成員可以把具名快捷加入圈子，其他人開枱「快捷玩法」見到 groups 圖示嗰啲就可以一撳套用。\n'
        '開枱亦可撳「加入圈子」把而家規則加做共享快捷。兩樣嘢分開，唔好混淆。',
  ),
  TutorialPage(
    icon: 'tune',
    title: '改快捷同預設並儲存',
    body: '個人快捷：開枱長按某個快捷 →「改內容」改規則 →「儲存」（亦可改名／刪除）。\n'
        '圈子共享快捷：我的圈子 → 共享快捷 → 撳個快捷改規則同名稱 → 儲存。\n'
        '圈子預設玩法：擁有者撳「預設玩法」改完儲存（或清除）。改完要見到「已儲存」提示先算成功。',
  ),
  TutorialPage(
    icon: 'devices',
    title: '手機 App 同網頁',
    body: '• Android／iOS App：可本機模式；訂閱走商店（若已設定）；功能同網頁（圈子聊天／共享快捷／戰績金額等）\n'
        '• 網頁（/app）：跟伺服器；通常要登入；Premium 由帳號決定\n'
        '• 加入主畫面：Android Chrome 可「安裝應用程式」；iPhone Safari 分享 →「加入主畫面」——用麻雀發燒友圖示全螢幕開\n'
        '兩邊打嘅牌局，Premium 登入後會經雲同步對齊。',
  ),
  TutorialPage(
    icon: 'check_circle',
    title: '完！',
    body: '記住：右上「教學」隨時重睇；「跳過」唔會鎖死任何功能。\n'
        '開枱打幾鋪 → 找數寫入對帳 →（Premium）等同步就得。\n'
        '祝各位糊大牌！',
  ),
];
