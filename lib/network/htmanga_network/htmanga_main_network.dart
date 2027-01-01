import 'dart:convert';
import 'dart:math';
import 'package:dio/dio.dart';
import 'package:pica_comic/comic_source/built_in/ht_manga.dart';
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/foundation/log.dart';
import 'package:pica_comic/network/cache_network.dart';
import 'package:pica_comic/network/cookie_jar.dart';
import 'package:pica_comic/network/htmanga_network/models.dart';
import 'package:pica_comic/network/app_dio.dart';
import 'package:pica_comic/network/res.dart';
import 'package:html/dom.dart';
import 'package:html/parser.dart';
import 'package:pica_comic/pages/pre_search_page.dart';
import 'package:pica_comic/tools/extensions.dart';
import 'package:pica_comic/tools/translations.dart';
import '../../base.dart';

class HtmangaNetwork {
  ///用于获取绅士漫画的网络请求类
  factory HtmangaNetwork() => _cache ?? (_cache = HtmangaNetwork._create());

  static HtmangaNetwork? _cache;

  HtmangaNetwork._create();

  static String get baseUrl => appdata.settings[31];

  void logout() {
    SingleInstanceCookieJar.instance?.deleteUri(Uri.parse(baseUrl));
  }

  ///基本的Get请求
  Future<Res<String>> get(String url,
      {bool cache = true, Map<String, String>? headers}) async {
    var dio = CachedNetwork();
    try {
      var res = await dio.get(
          url,
          BaseOptions(headers: {
            "User-Agent": webUA,
            if (headers != null) ...headers
          }),
          cookieJar: SingleInstanceCookieJar.instance,
          expiredTime: cache ? CacheExpiredTime.short : CacheExpiredTime.no);
      if(res.url.contains("users-login")){
        return Res(null, errorMessage: "未登录或登录到期".tl);
      }
      return Res(res.data);
    } on DioException catch (e) {
      if (e.type == DioExceptionType.connectionTimeout ||
          e.type == DioExceptionType.sendTimeout ||
          e.type == DioExceptionType.receiveTimeout) {
        return const Res(null, errorMessage: "连接超时");
      } else {
        return Res(null, errorMessage: e.toString());
      }
    } catch (e) {
      return Res(null, errorMessage: e.toString());
    }
  }

  ///基本的Post请求
  Future<Res<String>> post(String url, String data) async {
    var dio = logDio(BaseOptions(headers: {
      "User-Agent": webUA,
      "Content-Type": "application/x-www-form-urlencoded; charset=UTF-8"
    }));
    dio.interceptors.add(CookieManagerSql(SingleInstanceCookieJar.instance!));
    try {
      var res = await dio.post(url, data: data);
      return Res(res.data);
    } on DioException catch (e) {
      if (e.type == DioExceptionType.connectionTimeout ||
          e.type == DioExceptionType.sendTimeout ||
          e.type == DioExceptionType.receiveTimeout) {
        return const Res(null, errorMessage: "连接超时");
      } else {
        return Res(null, errorMessage: e.toString());
      }
    } catch (e) {
      return Res(null, errorMessage: e.toString());
    }
  }

  ///登录
  Future<Res<bool>> login(String account, String pwd, [bool saveData = true]) async {
    var res = await post("$baseUrl/users-check_login.html",
        "login_name=${Uri.encodeComponent(account)}&login_pass=${Uri.encodeComponent(pwd)}");
    if (res.error) {
      return Res(null, errorMessage: res.errorMessage);
    }
    try {
      var json = const JsonDecoder().convert(res.data);
      if (json["html"].contains("登錄成功")) {
        return const Res(true);
      }
      return Res(null, errorMessage: json["html"]);
    } catch (e) {
      return Res(null, errorMessage: e.toString());
    }
  }

  Future<Res<bool>> loginFromAppdata() async {
    var res = await htManga.reLogin();
    return res ? const Res(true) : const Res.error("error");
  }

  Future<Res<HtHomePageData>> getHomePage() async {
    var res = await get(baseUrl, cache: false);
    if (res.error) {
      return Res(null, errorMessage: res.errorMessage);
    }
    try {
      var document = parse(res.data);
      var titles = document.querySelectorAll("div.title_sort");
      var comicBlocks = document.querySelectorAll("div.bodywrap");
      Map<String, String> titleRes = {};
      for (var title in titles) {
        var text = title.querySelector("div.title_h2")!.text;
        text = text.replaceAll("\n", "").removeAllBlank;
        var link = title.querySelector("div.r > a")!.attributes["href"]!;
        link = baseUrl + link;
        titleRes[text] = link;
      }
      var comicsRes = <List<HtComicBrief>>[];
      for (var block in comicBlocks) {
        var cs = block.querySelectorAll("div.gallary_wrap > ul.cc > li");
        var comics = <HtComicBrief>[];
        for (var c in cs) {
          var link = c.querySelector("div.pic_box > a")!.attributes["href"]!;
          var id = RegExp(r"(?<=-aid-)[0-9]+").firstMatch(link)![0]!;
          var image =
              c.querySelector("div.pic_box > a > img")!.attributes["src"]!;
          image = "https:$image";
          var name = c.querySelector("div.info > div.title > a")!.text;
          var infoCol = c.querySelector("div.info > div.info_col")!.text;
          var lr = infoCol.split(",");
          var time = lr[0].trim();
          var info = lr.length > 1 ? lr[1] : "";
          var isChapter = info.contains("話");
          var pagesStr = "";
          for (int i = 0; i < info.length; i++) {
            if (info[i].isNum) {
              pagesStr += info[i];
            }
          }
          var count = pagesStr == "" ? 0 : int.parse(pagesStr);
          try {
            comics.add(HtComicBrief(name, time, image, id,
                isChapter ? 0 : count,
                chapterCount: isChapter ? count : 0));
          } finally {}
        }
        comicsRes.add(comics);
      }
      if (comicsRes.length != titleRes.length) {
        throw Exception("漫画块数量和标题数量不相等");
      }
      return Res(HtHomePageData(comicsRes, titleRes));
    } catch (e, s) {
      LogManager.addLog(LogLevel.error, "Data Analyze", "$e\n$s");
      return Res(null, errorMessage: "解析失败: $e");
    }
  }

  /// 获取给定漫画列表页面的漫画
  Future<Res<List<HtComicBrief>>> getComicList(String url, int page, {bool searchPage = false}) async {
    if (page != 1) {
      if (url.contains("search")) {
        url = "$url&p=$page";
      } else if (url.contains("ranking")) {
        url = url.replaceAll("ranking", "ranking-page-$page");
      } else {
        if (!url.contains("-")) {
          url = url.replaceAll(".html", "-.html");
        }
        url = url.replaceAll("index", "");
        var lr = url.split("albums-");
        lr[1] = "index-page-$page${lr[1]}";
        url = "${lr[0]}albums-${lr[1]}";
      }
    }
    var res = await get(url, cache: false);
    if (res.error) {
      return Res(null, errorMessage: res.errorMessage);
    }
    try {
      var document = parse(res.data);
      var comics = <HtComicBrief>[];
      for (var comic in document
          .querySelectorAll("div.grid div.gallary_wrap > ul.cc > li")) {
        try {
          var link =
              comic.querySelector("div.pic_box > a")!.attributes["href"]!;
          var id = RegExp(r"(?<=-aid-)[0-9]+").firstMatch(link)![0]!;
          var image =
              comic.querySelector("div.pic_box > a > img")!.attributes["src"]!;
          image = "https:$image";
          var name = comic
              .querySelector("div.info > div.title > a")!
              .attributes["title"]
              ?.replaceAll("<em>", "")
              .replaceAll("</em>", "");
          name = name ??
              comic
                  .querySelector("div.info > div.title > a")!
                  .text
                  .replaceAll("<em>", "")
                  .replaceAll("</em>", "");
          var infoCol = comic.querySelector("div.info > div.info_col")!.text;
          var lr = infoCol.split("，");
          var time = lr.length > 1 ? lr[1].removeAllBlank : "";
          time = time.replaceAll("\n", "");
          var info = lr[0];
          var isChapter = info.contains("話");
          var pagesStr = "";
          for (int i = 0; i < info.length; i++) {
            if (info[i].isNum) {
              pagesStr += info[i];
            }
          }
          var count = pagesStr == "" ? 0 : int.parse(pagesStr);
          comics.add(HtComicBrief(name, time, image, id,
              isChapter ? 0 : count,
              chapterCount: isChapter ? count : 0));
        } catch (e) {
          continue;
        }
      }
      int pages;
      try {
        if(searchPage){
          var result = int.parse(document.querySelectorAll("p.result > b")[0].text.nums);
          var comicsOnePage = document.querySelectorAll("div.grid div.gallary_wrap > ul.cc > li").length;
          pages = result ~/ comicsOnePage + 1;
        }else{
          var pagesLink = document.querySelectorAll("div.f_left.paginator > a");
          pages = int.parse(pagesLink.last.text);
        }
      } catch (e) {
        pages = 1;
      }
      return Res(comics, subData: pages);
    } catch (e, s) {
      LogManager.addLog(LogLevel.error, "Data Analyse", "$e\n$s");
      return Res(null, errorMessage: e.toString());
    }
  }

  Future<Res<List<HtComicBrief>>> search(String keyword, int page,
      [String sort = "create_time_DESC"]) {
    if (keyword != "") {
      appdata.searchHistory.remove(keyword);
      appdata.searchHistory.add(keyword);
      appdata.writeHistory();
    }
    Future.delayed(const Duration(milliseconds: 300),
            () => StateController.find<PreSearchController>().update())
        .onError((error, stackTrace) => null);
    return getComicList(
        "$baseUrl/search/?q=${Uri.encodeComponent(keyword)}&f=_all&s=$sort&syn=yes",
        page, searchPage: true);
  }

  /// 获取漫画详情, 合集同时解析章节目录
  Future<Res<HtComicInfo>> getComicInfo(String id) async {
    var res = await get("$baseUrl/photos-index-aid-$id.html", cache: false);
    if (res.error) {
      return Res(null, errorMessage: res.errorMessage);
    }
    try {
      var document = parse(res.data);
      var name = document.querySelector("div.userwrap > h2")!.text;
      var coverPath = document
          .querySelector(
              "div.userwrap > div.asTB > div.asTBcell.uwthumb > img")!
          .attributes["src"]!;
      coverPath = "https://${coverPath.replaceFirst(RegExp(r'^/+'), '')}";
      var labels = document.querySelectorAll("div.asTBcell.uwconn > label");
      var category = "";
      var pages = 0;
      for (var label in labels) {
        var text = label.text;
        if (text.contains("分類") && text.contains("：")) {
          category = text.split("：")[1].trim();
        } else if (text.contains("頁數") && text.contains("：")) {
          pages = int.tryParse(
                  RegExp(r"\d+").firstMatch(text.split("：")[1])?[0] ?? "") ??
              0;
        }
      }
      var tagsDom = document.querySelectorAll("a.tagshow");
      var tags = <String, String>{};
      for (var tag in tagsDom) {
        // 列表模式下的章节链接也复用了 tagshow 样式, 需排除
        if (tag.attributes.containsKey("data-chid")) continue;
        var link = tag.attributes["href"] ?? "";
        tags[tag.text] = link;
      }
      var description =
          document.querySelector("div.asTBcell.uwconn > p")?.text ?? "";
      var uploader =
          document.querySelector("div.asTBcell.uwuinfo > a > p")?.text ?? "";
      var avatarSrc = document
          .querySelector("div.asTBcell.uwuinfo > a > img")
          ?.attributes["src"];
      var avatar = avatarSrc == null
          ? ""
          : (avatarSrc.startsWith("http")
              ? avatarSrc
              : (avatarSrc.startsWith("//")
                  ? "https:$avatarSrc"
                  : "$baseUrl/$avatarSrc"));
      var uploadNum = int.tryParse(
              document.querySelector("div.asTBcell.uwuinfo > p > font")?.text ??
                  "0") ??
          0;
      // 合集作品包含章节目录, 解析所有分页的章节
      var chapters = await _collectChapters(document, id);
      var photosDom = document.querySelectorAll("div.pic_box.tb > a > img");
      // 合集的 pic_box 是章节封面, 不作为作品预览图
      var photos = chapters.isNotEmpty
          ? <String>[]
          : List<String>.generate(photosDom.length,
              (index) => "https:${photosDom[index].attributes["src"]!}");
      return Res(HtComicInfo(id, coverPath, name, category, pages, tags,
          description, uploader, avatar, uploadNum, photos,
          chapters: chapters));
    } catch (e, s) {
      LogManager.addLog(LogLevel.error, "Data Analyse", "$e\n$s");
      return Res(null, errorMessage: e.toString());
    }
  }

  /// 仅获取合集的章节目录, 普通作品返回空列表
  Future<Res<List<HtChapter>>> getChapters(String id) async {
    var res = await get("$baseUrl/photos-index-aid-$id.html", cache: false);
    if (res.error) {
      return Res(null, errorMessage: res.errorMessage);
    }
    try {
      var document = parse(res.data);
      return Res(await _collectChapters(document, id));
    } catch (e, s) {
      LogManager.addLog(LogLevel.error, "Data Analyse", "$e\n$s");
      return Res(null, errorMessage: e.toString());
    }
  }

  /// 从合集详情页解析章节目录, 并处理章节列表分页
  Future<List<HtChapter>> _collectChapters(
      Document document, String id) async {
    var chapters = _parseChapters(document);
    var pub = document.querySelector("#sr_pub");
    if (pub != null) {
      var order = pub.attributes["data-order"] ?? "asc";
      var total = int.tryParse(pub.attributes["data-total"] ?? "") ?? 0;
      var per = int.tryParse(pub.attributes["data-per"] ?? "") ?? 12;
      var maxPage = (total > 0 && per > 0) ? (total + per - 1) ~/ per : 1;
      var pageUrl = pub.attributes["data-pageurl"] ?? "";
      for (var page = 2; page <= maxPage; page++) {
        var url = "$baseUrl/photos-index-aid-$id-page-$page.html";
        if (pageUrl.isNotEmpty) {
          var path = Uri.decodeFull(pageUrl)
              .replaceAll("[#page#]", "$page")
              .replaceAll("%5B%23page%23%5D", "$page");
          url = path.startsWith("http")
              ? path
              : "$baseUrl${path.startsWith("/") ? "" : "/"}$path";
        }
        var pageRes = await get(url, cache: false);
        if (pageRes.error) break;
        chapters.addAll(_parseChapters(parse(pageRes.data)));
      }
      var seen = <String>{};
      var result = <HtChapter>[];
      for (var chapter in chapters) {
        if (seen.add(chapter.id)) {
          result.add(chapter);
        }
      }
      _sortChapters(result, order);
      return result;
    }
    return chapters;
  }

  /// 解析详情页中的章节目录, 兼容列表模式与缩略图模式
  List<HtChapter> _parseChapters(Document document) {
    var chapters = <HtChapter>[];
    for (var element in document.querySelectorAll("[data-chid]")) {
      var chapterId = element.attributes["data-chid"]?.trim() ?? "";
      if (chapterId.isEmpty) continue;
      String title;
      if (element.localName == "a") {
        title = element.text;
      } else {
        var ep = element.querySelector(".sr_ep")?.text.trim() ?? "";
        var nameEl = element.querySelector(".title .name a") ??
            element.querySelector("a[href*='photos-slide']");
        var name = (nameEl?.attributes["title"] ?? nameEl?.text ?? "").trim();
        title = [ep, name].where((e) => e.isNotEmpty).join(" ");
      }
      title = title.replaceAll(RegExp(r"\s+"), " ").trim();
      if (title.isEmpty) {
        title = "第${chapters.length + 1}話";
      }
      chapters.add(HtChapter(chapterId, title));
    }
    return chapters;
  }

  /// 章节按话数升序排列; 标题不含话数时按站点返回顺序处理
  void _sortChapters(List<HtChapter> chapters, String order) {
    var numbers = <int?>[];
    for (var chapter in chapters) {
      var match = RegExp(r"第\s*(\d+)\s*[話话章]").firstMatch(chapter.title);
      numbers.add(match == null ? null : int.tryParse(match[1]!));
    }
    if (chapters.isNotEmpty && numbers.every((e) => e != null)) {
      var indexes = List<int>.generate(chapters.length, (i) => i);
      indexes.sort((a, b) {
        var r = numbers[a]!.compareTo(numbers[b]!);
        return r != 0 ? r : a.compareTo(b);
      });
      var sorted = [for (var i in indexes) chapters[i]];
      chapters
        ..clear()
        ..addAll(sorted);
    } else if (order == "desc") {
      var reversed = chapters.reversed.toList();
      chapters
        ..clear()
        ..addAll(reversed);
    }
  }

  Future<Res<List<String>>> getThumbnails(String id, int page) async {
    var res = await get("$baseUrl/photos-index-page-$page-aid-$id.html");
    if (res.error) {
      return Res(null, errorMessage: res.errorMessage);
    }
    try {
      var document = parse(res.data);
      var photosDom = document.querySelectorAll("div.pic_box.tb > a > img");
      var photos = List<String>.generate(photosDom.length,
          (index) => "https:${photosDom[index].attributes["src"]!}");
      return Res(photos);
    } catch (e, s) {
      LogManager.addLog(LogLevel.error, "Data Analyse", "$e\n$s");
      return Res(null, errorMessage: e.toString());
    }
  }

  Future<Res<List<String>>> getImages(String id) async {
    var res = await _getGalleryImages(id);
    if (res.error) {
      return res;
    }
    if (res.data.isNotEmpty) {
      return res;
    }
    // 合集页的 gallery 接口只返回占位内容, 回退到第一章
    var chaptersRes = await getChapters(id);
    if (!chaptersRes.error && chaptersRes.data.isNotEmpty) {
      var chapterRes = await _getGalleryImages(chaptersRes.data.first.id);
      if (chapterRes.error) {
        return chapterRes;
      }
      if (chapterRes.data.isNotEmpty) {
        return chapterRes;
      }
    }
    return const Res(null, errorMessage: "未找到图片");
  }

  Future<Res<List<String>>> _getGalleryImages(String id) async {
    var res = await get("$baseUrl/photos-gallery-aid-$id.html", cache: false);
    if (res.error) {
      return Res(null, errorMessage: res.errorMessage);
    }
    try {
      var urls = RegExp(r'''(?<=//)[^\\"'<>|`\s]+''').allMatches(res.data);
      var images = <String>[];
      for (var url in urls) {
        var image = "https://${url[0]!}";
        if (!images.contains(image)) {
          images.add(image);
        }
      }
      return Res(images);
    } catch (e, s) {
      LogManager.addLog(LogLevel.error, "Data Analyse", "$e\n$s");
      return Res(null, errorMessage: e.toString());
    }
  }

  /// 获取收藏夹
  ///
  /// 返回Map, 值为收藏夹名，键为ID
  Future<Res<Map<String, String>>> getFolders() async {
    var res = await get(
        "$baseUrl/users-addfav-id-210814.html",
        cache: false);
    if (res.error) {
      return Res(null, errorMessage: res.errorMessage);
    }
    try {
      var document = parse(res.data);
      var data = <String, String>{};
      for (var option in document.querySelectorAll("option")) {
        if (option.attributes["value"] == "") continue;
        data[option.attributes["value"]!] = option.text;
      }
      return Res(data);
    } catch (e, s) {
      LogManager.addLog(LogLevel.error, "Data Analyse", "$e\n$s");
      return Res(null, errorMessage: e.toString());
    }
  }

  Future<bool> createFolder(String name) async => !(await post(
          "$baseUrl/users-favc_save-id.html",
          "favc_name=${Uri.encodeComponent(name)}"))
      .error;

  Future<bool> deleteFolder(String id) async => !(await get(
          "$baseUrl/users-favclass_del-id-$id.html"
          "?ajax=true&_t=${Random.secure().nextDouble()}",
          cache: false))
      .error;

  Future<Res<bool>> addFavorite(String comicId, String folderId) async {
    var res = await post(
        "$baseUrl/users-save_fav-id-$comicId.html", "favc_id=$folderId");
    if (res.error) {
      return Res(null, errorMessage: res.errorMessage);
    }
    return const Res(true);
  }

  Future<Res<bool>> delFavorite(String favoriteId) async {
    var res = await get(
      "$baseUrl/users-fav_del-id-$favoriteId.html?"
      "ajax=true&_t=${Random.secure().nextDouble()}",
      cache: false,
    );
    if (res.error) {
      return Res(null, errorMessage: res.errorMessage);
    }
    return const Res(true);
  }

  ///获取收藏夹中的漫画
  Future<Res<List<HtComicBrief>>> getFavoriteFolderComics(
      String folderId, int page) async {
    var res = await get(
      "$baseUrl/users-users_fav-page-$page-c-$folderId.html",
      cache: false,
    );
    if (res.error) {
      return Res(null, errorMessage: res.errorMessage);
    }
    try {
      var document = parse(res.data);
      var comics = <HtComicBrief>[];
      for (var comic in document.querySelectorAll("div.asTB")) {
        var cover = comic
            .querySelector("div.asTBcell.thumb > div > img")!
            .attributes["src"]!;
        cover = "https:$cover";
        var time = comic
            .querySelector("div.box_cel.u_listcon > p.l_catg > span")!
            .text
            .replaceAll("創建時間：", "");
        var name =
            comic.querySelector("div.box_cel.u_listcon > p.l_title > a")!.text;
        var link = comic
            .querySelector("div.box_cel.u_listcon > p.l_title > a")!
            .attributes["href"]!;
        var id = RegExp(r"(?<=-aid-)[0-9]+").firstMatch(link)![0]!;
        var info =
            comic.querySelector("div.box_cel.u_listcon > p.l_detla")!.text;
        var pages = int.parse(RegExp(r"(?<=頁數：)[0-9]+").firstMatch(info)![0]!);
        var delUrl = comic
            .querySelector("div.box_cel.u_listcon > p.alopt > a")!
            .attributes["onclick"]!;
        var favoriteId = RegExp(r"(?<=del-id-)[0-9]+").firstMatch(delUrl)![0];
        comics.add(
            HtComicBrief(name, time, cover, id, pages, favoriteId: favoriteId));
      }
      int pages;
      try {
        var pagesLink = document.querySelectorAll("div.f_left.paginator > a");
        pages = int.parse(pagesLink.last.text);
      } catch (e) {
        pages = page;
      }
      return Res(comics, subData: pages);
    } catch (e, s) {
      LogManager.addLog(LogLevel.error, "Data Analyse", "$e\n$s");
      return Res(null, errorMessage: e.toString());
    }
  }
}
