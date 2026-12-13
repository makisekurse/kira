import 'dart:typed_data';

/// 书架等本地搜索用的轻量中文繁简归一化工具（无第三方依赖）。
///
/// 将输入统一为小写、折叠空白，并将常见繁体/异体汉字映射为简体，
/// 便于在拷贝/热辣等以繁体书名为主的书架中用简体关键词即时检索。
final class ZhSearchNormalizer {
  const ZhSearchNormalizer._();

  static const int _tableBase = 0x4E1F;
  static const int _tableSpan = 20862;

  // 严格一一对应的唯一繁→简映射串（覆盖漫画/轻小说书名、作者与常见词高频字）。
  static const String _traditional =
      '萬與專業叢東絲丟兩嚴喪個豐臨為麗舉麼義烏樂喬習鄉書買亂爭於虧雲亞產畝親褻億僅從侖倉儀們價眾優夥會傘偉傳傷倫偽佇體餘傭來俠侶偵側僑儂儘償儲兒兌黨蘭關興茲養獸內岡冊寫軍農沖決況凍淨淒準涼減湊凜幾鳳憑凱擊鑿劃劉則剛創刪別劑剝劇務動勵勁勞勢勳勸勻區醫華協單賣衛卻廠廳歷厲壓厭廁廂廈廚縣參雙發變敘疊葉號嘆籲後嚇呂嗎聽啟吳吶員週響啞嘩喲喚問嗆嗚嘗嘯噴囉園國圍圖團圓場壞塊堅壇壟壘墜墮墾壯壽夠夢夾奪奮獎奧妝婦媽娛婁嬰嬸嬌孃學孫寧寶實宮寬賓審寵對尋導將爾塵堯尷層屍屬歲島崗嵐嶺嶽幣帥師帳帶幀幫幹並廣莊慶庫應廟龐廢開異棄張強彈歸當錄彙徑復徵徹憶態總恥懇惡惱悅懸憫悶愛慘慣慮憂憐憲懷懶懼戀戲戰戶撲執擴掃揚擾撫拋摳掄搶護報擔擬攏揀擁攔擰撥擇掛摯攣挾撈損撿換搗據掙採擄擲撣摻揮搖攜攝擺攤摺撻擋擠擱攙攢攪攬敵敗斂數齋鬥斷無舊時晉曬曉晝暫暢曆曖曠術樸機殺雜權條楊傑極構槍楓櫃標棟欄樹棲樣檔橋樺檢棗欖樓橫櫥檜櫛櫻歡歐欽歎殲歿殘殞殤殭殮殯殼毀畢氣氫匯漢湯沒溝滄瀝淪淚瀉潑澤潔灑淺漿澆濁測濟瀏渾濃濱塗湧濤澇漣渦渙滌潤澗漲澀澱淵漸漁滲溫灣濕潰濺滾滯滿濾濫灘漬潛潯瀾瀆瀋瀕瀘瀟瀦瀧瀨瀰滅燈靈災燦爐點煉熾爍爛煩燒燙熱煥煆煙煬煢燉營燭燴燼燻燿爺牆牘牽犧狀猶獨狹獅猙獄獵貓獻獪險獲瑪環現瑣瑤瑩璽瓊電畫疇療痙痠瘧瘡癆癇癒癡癢癥癩癬癲癮皚皺監蓋盜盤盡盧盪睜著瞇瞞瞭瞼矇矚矯碼磚硯礫礎碩確磯礙礦礪礬禮祕禱禍祿禪禦種積稱稅穀蘇穎穩穫窮窩窪窯窺竄竅竇竊競筆筍篩箏籌簽簡範築篤簍簫簷簾籃籠籤籬類糧糰糾紀約紅紋納紐純紗紙級紛紡緊紮細紳紹紺終組絆結絕絞絡給絨統絳絹綁綏經綜綠綢維綱網綴綵綸綺綻綽綾綿緋緒線緝締編緩緬緯練緻縈縛縫縮縱績繃繆織繕繞繡繪繩繫繭繳繹繼繽續纏纓纖纜羅罰罷罵羈羨翹聖聞聯聰聲聳職聾肅腸腎腫脹脅膽勝脈腦脫臉腳膚膠膩膿臍臘臟臠臥臺艦艙艱艷節蘆蒼薦莖莢萊蓮葦蔥蔭蔔蕭蕪薈薊薑薔薩藍藝藥藪藹藺蘊蘋蘿處虛虜蟲蠶蠻蛻蝸蠟蝕蝦蝨蠅蟬蟻蠍贏蠣蠱衝襪補裝裡褲製複襖襲見規覓視覽覺觀觸訂計訊討訓託記訛訝訟訣訪設許訴診註證評詛詞詠詢試詩詫詬詭詮詰話該詳詼誅誇誌認誑誕誘語誠誡誣誤誦誨說誰課誼調諂談請諏諒論諦諧諫諭諮諱諷諸諺諾謀謁謂謄謊謎謐謗謙講謝謠謨謫謬謳謹譚譜識譙譯議譽讀讓讚豈豎豔豬貝貞負財貢貧貨販貪貫責貯貴貶貸費貼貽貿賀賂賃賄資賈賊賑賜賞賠賢賤賦質賬賭賴賺購賽贊贈贛趕趨躍踐蹤蹟躋踴躊躑軀車軋軌軒軟較載輔輕輛輝輟輩輪輯輸輻轉轍轟辦辭辯還這進遠違連遲選遜遞遊運過遙適遷遺遼邁邊邏郵鄰鄭鄧釀醜醬釁釋針釘釣釧釵鈍鈔鈕鈞鈣鈴鈷鈸鈺鈾鐵鉑鉛鉚鉤鉸鉻銀銅銑銘銜銷鋁鋅銳錯錨錫鋼錐錦鍋鍵鍾鍛鍬鎮鎖鎗鎔鏈鏡鏢鐘鑑鑄鑒鑰鑲長門閃閉閏閒間閔閘閡閣閥閨閩閭閱閻閹閾闊闌闔闕闖闡闢隊階陽陰陣際陸陳隕隱隨隸隻雛雞離難霧靂靜鞏韋韌韓韻頁頂頃項順須預頑頒頓頗領頜頡頭頰頸頻顆題額顏願顛顧顯風飄飆飛飢飯飲飾飽飼餌饒餃餅餚館饋饑馬馭馮駝馳馴駁駐駒駕駛駟駿騎騙騷驅驟驗驚驛髮鬆鬍鬧鬱魚魯鮮鯉鯨鱷鳥鳴鴉鴨鴻鴿鵝鵑鵬鶴鷹鷺鸚鹽麥麵黃齊齒齡龍龜裏劍瘋達鋒餓';
  static const String _simplified =
      '万与专业丛东丝丢两严丧个丰临为丽举么义乌乐乔习乡书买乱争于亏云亚产亩亲亵亿仅从仑仓仪们价众优伙会伞伟传伤伦伪伫体余佣来侠侣侦侧侨侬尽偿储儿兑党兰关兴兹养兽内冈册写军农冲决况冻净凄准凉减凑凛几凤凭凯击凿划刘则刚创删别剂剥剧务动励劲劳势勋劝匀区医华协单卖卫却厂厅历厉压厌厕厢厦厨县参双发变叙叠叶号叹吁后吓吕吗听启吴呐员周响哑哗哟唤问呛呜尝啸喷啰园国围图团圆场坏块坚坛垄垒坠堕垦壮寿够梦夹夺奋奖奥妆妇妈娱娄婴婶娇娘学孙宁宝实宫宽宾审宠对寻导将尔尘尧尴层尸属岁岛岗岚岭岳币帅师帐带帧帮干并广庄庆库应庙庞废开异弃张强弹归当录汇径复征彻忆态总耻恳恶恼悦悬悯闷爱惨惯虑忧怜宪怀懒惧恋戏战户扑执扩扫扬扰抚抛抠抡抢护报担拟拢拣拥拦拧拨择挂挚挛挟捞损捡换捣据挣采掳掷掸掺挥摇携摄摆摊折挞挡挤搁搀攒搅揽敌败敛数斋斗断无旧时晋晒晓昼暂畅历暧旷术朴机杀杂权条杨杰极构枪枫柜标栋栏树栖样档桥桦检枣榄楼横橱桧栉樱欢欧钦叹歼殁残殒殇僵殓殡壳毁毕气氢汇汉汤没沟沧沥沦泪泻泼泽洁洒浅浆浇浊测济浏浑浓滨涂涌涛涝涟涡涣涤润涧涨涩淀渊渐渔渗温湾湿溃溅滚滞满滤滥滩渍潜浔澜渎沈濒泸潇潴泷濑弥灭灯灵灾灿炉点炼炽烁烂烦烧烫热焕煅烟炀茕炖营烛烩烬熏耀爷墙牍牵牺状犹独狭狮狰狱猎猫献狯险获玛环现琐瑶莹玺琼电画畴疗痉酸疟疮痨痫愈痴痒症癞癣癫瘾皑皱监盖盗盘尽卢荡睁着眯瞒了睑蒙瞩矫码砖砚砾础础确矶碍矿砺矾礼秘祷祸禄禅御种积称税谷苏颖稳获穷窝洼窑窥窜窍窦窃竞笔笋筛筝筹签简范筑笃篓箫檐帘篮笼签篱类粮团纠纪约红纹纳纽纯纱纸级纷纺紧扎细绅绍绀终组绊结绝绞络给绒统绛绢绑绥经综绿绸维纲网缀彩纶绮绽绰绫绵绯绪线缉缔编缓缅纬练致萦缚缝缩纵绩绷缪织缮绕绣绘绳系茧缴绎继缤续缠缨纤缆罗罚罢骂羁羡翘圣闻联聪声耸职聋肃肠肾肿胀胁胆胜脉脑脱脸脚肤胶腻脓脐腊脏脔卧台舰舱艰艳节芦苍荐茎荚莱莲苇葱荫卜萧芜荟蓟姜蔷萨蓝艺药薮蔼蔺蕴苹萝处虚虏虫蚕蛮蜕蜗蜡蚀虾虱蝇蝉蚁蝎赢蛎蛊冲袜补装里裤制复袄袭见规觅视览觉观触订计讯讨训托记讹讶讼诀访设许诉诊注证评诅词咏询试诗诧诟诡诠诘话该详诙诛夸志认诳诞诱语诚诫诬误诵诲说谁课谊调谄谈请诹谅论谛谐谏谕咨讳讽诸谚诺谋谒谓誊谎谜谧谤谦讲谢谣谟谪谬讴谨谭谱识谯译议誉读让赞岂竖艳猪贝贞负财贡贫货贩贪贯责贮贵贬贷费贴贻贸贺赂赁贿资贾贼赈赐赏赔贤贱赋质账赌赖赚购赛赞赠赣赶趋跃践踪迹跻踊踌踯躯车轧轨轩软较载辅轻辆辉辍辈轮辑输辐转辙轰办辞辩还这进远违连迟选逊递游运过遥适迁遗辽迈边逻邮邻郑邓酿丑酱衅释针钉钓钏钗钝钞钮钧钙铃钴钹钰铀铁铂铅铆钩铰铬银铜铣铭衔销铝锌锐错锚锡钢锥锦锅键钟锻锹镇锁枪镕链镜镖钟鉴铸鉴钥镶长门闪闭闰闲间闵闸阂阁阀闺闽闾阅阎阉阈阔阑阖阙闯阐辟队阶阳阴阵际陆陈陨隐随隶只雏鸡离难雾雳静巩韦韧韩韵页顶顷项顺须预顽颁顿颇领颌颉头颊颈频颗题额颜愿颠顾显风飘飙飞饥饭饮饰饱饲饵饶饺饼肴馆馈饥马驭冯驼驰驯驳驻驹驾驶驷骏骑骗骚驱骤验惊驿发松胡闹郁鱼鲁鲜鲤鲸鳄鸟鸣鸦鸭鸿鸽鹅鹃鹏鹤鹰鹭鹦盐麦面黄齐齿龄龙龟里剑疯达锋饿';

  static final Uint16List _table = _buildTable();

  static Uint16List _buildTable() {
    final table = Uint16List(_tableSpan);
    const count = _traditional.length;
    for (var i = 0; i < count; i++) {
      table[_traditional.codeUnitAt(i) - _tableBase] = _simplified.codeUnitAt(
        i,
      );
    }
    return table;
  }

  /// 将字符串归一化为小写简体、折叠空白，用于本地书架快速检索。
  static String normalize(String input) {
    final len = input.length;
    if (len == 0) return '';
    var start = 0;
    var end = len;
    while (start < end && _isTrimSpace(input.codeUnitAt(start))) {
      start++;
    }
    while (end > start && _isTrimSpace(input.codeUnitAt(end - 1))) {
      end--;
    }
    if (start >= end) return '';

    final table = _table;
    final out = Uint16List(end - start);
    var outLen = 0;
    var lastWasSpace = false;
    for (var i = start; i < end; i++) {
      var u = input.codeUnitAt(i);
      if (u == 0x20 || u == 0x3000 || u == 0x09 || u == 0x0A) {
        if (!lastWasSpace) {
          out[outLen++] = 0x20;
          lastWasSpace = true;
        }
        continue;
      }
      lastWasSpace = false;
      if (u >= 0x41 && u <= 0x5A) {
        u += 0x20;
      } else if (u >= _tableBase && u < _tableBase + _tableSpan) {
        final mapped = table[u - _tableBase];
        if (mapped != 0) u = mapped;
      } else if (u >= 0xC0 && u < 0x3000) {
        // 处理非 ASCII 拉丁/西里尔/希腊等大写字母。
        final lower = String.fromCharCode(u).toLowerCase();
        if (lower.length == 1) {
          u = lower.codeUnitAt(0);
        } else {
          // 极罕见 1->多 大小写展开，回退 StringBuffer 路径。
          return _normalizeFallback(input.substring(start, end));
        }
      }
      out[outLen++] = u;
    }
    return String.fromCharCodes(out, 0, outLen);
  }

  static String _normalizeFallback(String trimmed) {
    final table = _table;
    final buffer = StringBuffer();
    var lastWasSpace = false;
    for (final rune in trimmed.toLowerCase().runes) {
      if (rune == 0x20 || rune == 0x3000 || rune == 0x09 || rune == 0x0A) {
        if (!lastWasSpace) {
          buffer.writeCharCode(0x20);
          lastWasSpace = true;
        }
        continue;
      }
      lastWasSpace = false;
      if (rune >= _tableBase && rune < _tableBase + _tableSpan) {
        final mapped = table[rune - _tableBase];
        buffer.writeCharCode(mapped != 0 ? mapped : rune);
      } else {
        buffer.writeCharCode(rune);
      }
    }
    return buffer.toString();
  }

  static bool _isTrimSpace(int u) =>
      u <= 0x20 || u == 0x3000 || u == 0x00A0 || u == 0xFEFF;

  /// 多词空格分词 AND 匹配（调用方传入已 [normalize] 后的目标串与查询串）。
  static bool matchesNormalized(
    String normalizedHaystack,
    String normalizedQuery,
  ) {
    if (normalizedQuery.isEmpty) return true;
    if (normalizedHaystack.isEmpty) return false;
    final tokens = normalizedQuery.split(' ');
    for (final token in tokens) {
      if (token.isNotEmpty && !normalizedHaystack.contains(token)) {
        return false;
      }
    }
    return true;
  }
}
