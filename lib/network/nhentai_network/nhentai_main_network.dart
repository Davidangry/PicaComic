import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:html/dom.dart';
import 'package:pica_comic/base.dart';
import 'package:pica_comic/foundation/app.dart';
import 'package:pica_comic/foundation/log.dart';
import 'package:pica_comic/network/cloudflare.dart';
import 'package:pica_comic/network/cookie_jar.dart';
import 'package:pica_comic/network/nhentai_network/tags.dart';
import 'package:pica_comic/network/res.dart';
import 'package:pica_comic/tools/extensions.dart';
import 'package:pica_comic/tools/time.dart';
import 'package:pica_comic/tools/translations.dart';
import 'package:pica_comic/pages/pre_search_page.dart';
import '../app_dio.dart';
import 'models.dart';
import 'package:html/parser.dart';

export 'models.dart';

class NhentaiNetwork {
  factory NhentaiNetwork() => _cache ?? (_cache = NhentaiNetwork._create());

  NhentaiNetwork._create();

  static NhentaiNetwork? _cache;

  SingleInstanceCookieJar? cookieJar;

  bool logged = false;

  String baseUrl = "https://nhentai.net";

  static const String _thumbHost = "https://t3.nhentai.net";
  static const String _imageHost = "https://i3.nhentai.net";

  late Dio dio;

  Future<void> init() async {
    cookieJar = SingleInstanceCookieJar.instance;
    for (var cookie in cookieJar!.loadForRequest(Uri.parse(baseUrl))) {
      if (cookie.name == "sessionid") {
        logged = true;
      }
    }
    dio = logDio(BaseOptions(
      headers: {
        "Accept":
            "application/json, text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
        "Accept-Language": "zh-CN,zh-TW;q=0.9,zh;q=0.8,en-US;q=0.7,en;q=0.6",
        "Referer": "$baseUrl/",
      },
      validateStatus: (i) => i == 200 || i == 302,
    ));
    dio.interceptors.add(CookieManagerSql(cookieJar!));
    dio.interceptors.add(CloudflareInterceptor());
  }

  void logout() async {
    logged = false;
    cookieJar!.delete(Uri.parse(baseUrl), "sessionid");
  }

  String _csrfTokenFromCookies() {
    if (cookieJar == null) return "";
    for (var cookie in cookieJar!.loadForRequest(Uri.parse(baseUrl))) {
      if (cookie.name == "csrftoken") {
        return cookie.value;
      }
    }
    return "";
  }

  String _decodeHtmlEntities(String text) {
    if (!text.contains('&')) return text;
    return parseFragment(text).text ?? text;
  }

  String _resolveMediaUrl(String path, String host) {
    if (path.isEmpty) return "";
    if (path.startsWith("http://") || path.startsWith("https://")) return path;
    if (path.startsWith("//")) return "https:$path";
    var clean = path.startsWith("/") ? path.substring(1) : path;
    return "$host/$clean";
  }

  Future<Res<String>> get(String url) async {
    if (cookieJar == null) {
      await init();
    }
    try {
      var res = await dio.get<String>(url,
          options: Options(
            followRedirects: false,
            responseType: ResponseType.plain,
          ));
      if (res.statusCode == 302) {
        var path = res.headers["Location"]?.first ??
            res.headers["location"]?.first ??
            "";
        return get(Uri.parse(url).replace(path: path).toString());
      }
      return Res(res.data);
    } catch (e) {
      return Res(null, errorMessage: e.toString());
    }
  }

  Future<Res<String>> post(String url, dynamic data,
      [Map<String, String>? headers]) async {
    if (cookieJar == null) {
      await init();
    }
    try {
      var res = await dio.post<String>(url,
          data: data,
          options: Options(
            headers: headers,
            responseType: ResponseType.plain,
          ));
      return Res(res.data);
    } catch (e) {
      return Res(null, errorMessage: e.toString());
    }
  }

  NhentaiComicBrief parseComicJson(Map<String, dynamic> item) {
    var id = "${item["id"] ?? ""}";
    String rawName = (item["english_title"] ?? "").toString();
    if (rawName.isEmpty) {
      rawName = (item["japanese_title"] ?? "").toString();
    }
    if (rawName.isEmpty && item["title"] is Map) {
      var t = item["title"] as Map;
      rawName =
          (t["english"] ?? t["pretty"] ?? t["japanese"] ?? "").toString();
    }
    var name = _decodeHtmlEntities(rawName);

    String thumbPath = "";
    if (item["thumbnail"] is String) {
      thumbPath = item["thumbnail"];
    } else if (item["thumbnail"] is Map) {
      thumbPath = (item["thumbnail"]["path"] ?? "").toString();
    } else if (item["cover"] is Map) {
      thumbPath = (item["cover"]["path"] ?? "").toString();
    }
    var img = _resolveMediaUrl(thumbPath, _thumbHost);

    var lang = "Unknown";
    var tagsRes = <String>[];
    if (item["tag_ids"] is List) {
      for (var rawTag in item["tag_ids"]) {
        var tag = "$rawTag";
        if (tag == "12227") {
          lang = "English";
        } else if (tag == "6346") {
          lang = "日本語";
        } else if (tag == "29963") {
          lang = "中文";
        }
        if (nhentaiTags[tag] != null) {
          tagsRes.add(nhentaiTags[tag]!);
        }
      }
    }
    return NhentaiComicBrief(name, img, id, lang, tagsRes);
  }

  NhentaiComicBrief parseComic(Element comicDom) {
    var img = comicDom.querySelector("a > img")?.attributes["src"] ??
        comicDom.querySelector("a > img")?.attributes["data-src"] ??
        "";
    var name = comicDom.querySelector("div.caption")?.text ?? "";
    var id = comicDom.querySelector("a")?.attributes["href"]?.nums ?? "";
    var lang = "Unknown";
    var tags = comicDom.attributes["data-tags"] ?? "";
    if (tags.contains("12227")) {
      lang = "English";
    } else if (tags.contains("6346")) {
      lang = "日本語";
    } else if (tags.contains("29963")) {
      lang = "中文";
    }
    var tagsRes = <String>[];
    for (var tag in tags.split(" ")) {
      if (nhentaiTags[tag] != null) {
        tagsRes.add(nhentaiTags[tag]!);
      }
    }
    return NhentaiComicBrief(name, img, id, lang, tagsRes);
  }

  List<T> removeNullValue<T extends Object>(List<T?> list) {
    while (list.remove(null)) {}
    return List.from(list);
  }

  Future<Res<NhentaiHomePageData>> getHomePage([int? page]) async {
    int p = page ?? 1;
    var res = await get("$baseUrl/api/v2/galleries?page=$p");
    if (res.error) {
      return Res.fromErrorRes(res);
    }
    try {
      var latestJson = jsonDecode(res.data);
      var latestList = (latestJson["result"] as List? ?? [])
          .whereType<Map<String, dynamic>>()
          .map(parseComicJson)
          .toList();

      var popularList = <NhentaiComicBrief>[];
      if (p == 1) {
        var popRes = await get("$baseUrl/api/v2/galleries/popular");
        if (!popRes.error) {
          try {
            var popJson = jsonDecode(popRes.data);
            var rawPop =
                popJson is List ? popJson : (popJson["result"] as List? ?? []);
            popularList = rawPop
                .whereType<Map<String, dynamic>>()
                .map(parseComicJson)
                .toList();
          } catch (_) {
            // non-fatal
          }
        }
      }

      return Res(NhentaiHomePageData(popularList, latestList));
    } catch (e, s) {
      LogManager.addLog(LogLevel.error, "Data Analyse", "$e\n$s");
      return Res(null, errorMessage: "Failed to Parse Data: $e");
    }
  }

  Future<Res<bool>> loadMoreHomePageData(NhentaiHomePageData data) async {
    var res = await get("$baseUrl/api/v2/galleries?page=${data.page + 1}");
    if (res.error) {
      return Res.fromErrorRes(res);
    }
    try {
      var latestJson = jsonDecode(res.data);
      var latestList = (latestJson["result"] as List? ?? [])
          .whereType<Map<String, dynamic>>()
          .map(parseComicJson)
          .toList();
      data.latest.addAll(latestList);
      data.page++;
      return const Res(true);
    } catch (e, s) {
      LogManager.addLog(LogLevel.error, "Data Analyse", "$e\n$s");
      return Res(null, errorMessage: "Failed to Parse Data: $e");
    }
  }

  Future<Res<List<NhentaiComicBrief>>> search(String keyword, int page,
      [NhentaiSort sort = NhentaiSort.recent]) async {
    if (keyword.isNotEmpty) {
      if (appdata.searchHistory.contains(keyword)) {
        appdata.searchHistory.remove(keyword);
      }
      appdata.searchHistory.add(keyword);
      appdata.writeHistory();
    }
    var url = keyword.trim().isEmpty
        ? "$baseUrl/api/v2/galleries?page=$page"
        : "$baseUrl/api/v2/search?query=${Uri.encodeComponent(keyword)}&page=$page${sort.value}";
    var res = await get(url);
    if (res.error) {
      return Res.fromErrorRes(res);
    }
    try {
      var json = jsonDecode(res.data);
      var comics = (json["result"] as List? ?? [])
          .whereType<Map<String, dynamic>>()
          .map(parseComicJson)
          .toList();
      var numPages = (json["num_pages"] as num?)?.toInt() ?? 1;

      Future.microtask(() {
        try {
          StateController.find<PreSearchController>().update();
        } catch (e) {
          //
        }
      });

      if (comics.isEmpty) {
        return const Res([], subData: 0);
      }

      return Res(comics, subData: numPages);
    } catch (e, s) {
      LogManager.addLog(LogLevel.error, "Data Analyse", "$e\n$s");
      return Res(null, errorMessage: "Failed to Parse Data: $e");
    }
  }

  Future<Res<NhentaiComic>> getComicInfo(String id) async {
    if (id == "") {
      var randRes = await get("$baseUrl/api/v2/galleries/random");
      if (randRes.error) {
        return Res.fromErrorRes(randRes);
      }
      try {
        var randJson = jsonDecode(randRes.data);
        id = "${randJson["id"] ?? ""}";
        if (id.isEmpty) {
          return const Res(null, errorMessage: "Failed to get random gallery");
        }
      } catch (e, s) {
        LogManager.addLog(LogLevel.error, "Data Analyse", "$e\n$s");
        return Res(null, errorMessage: "Failed to Parse Data: $e");
      }
    }

    var res = await get("$baseUrl/api/v2/galleries/$id");
    if (res.error) {
      return Res.fromErrorRes(res);
    }
    try {
      var json = jsonDecode(res.data) as Map<String, dynamic>;
      id = "${json["id"] ?? id}";

      var titleMap = (json["title"] as Map?) ?? {};
      var title = _decodeHtmlEntities((titleMap["english"] ??
              titleMap["pretty"] ??
              titleMap["japanese"] ??
              "")
          .toString());
      var subTitle = _decodeHtmlEntities((titleMap["japanese"] ?? "").toString());

      var coverPath = "";
      if (json["cover"] is Map) {
        coverPath = (json["cover"]["path"] ?? "").toString();
      } else if (json["cover"] is String) {
        coverPath = json["cover"];
      } else if (json["thumbnail"] is Map) {
        coverPath = (json["thumbnail"]["path"] ?? "").toString();
      }
      var cover = _resolveMediaUrl(coverPath, _thumbHost);

      Map<String, List<String>> tags = {};
      if (json["tags"] is List) {
        for (var rawTag in json["tags"]) {
          if (rawTag is! Map) continue;
          var type = (rawTag["type"] ?? "").toString().toLowerCase();
          var name = (rawTag["name"] ?? "").toString();
          if (name.isEmpty) continue;
          var fieldName = switch (type) {
            "parody" => "Parodies",
            "character" => "Character",
            "tag" => "Tags",
            "artist" => "Artists",
            "group" => "Groups",
            "language" => "Languages",
            "category" => "Categories",
            _ => type.isEmpty
                ? "Tags"
                : "${type[0].toUpperCase()}${type.substring(1)}"
          };
          tags.putIfAbsent(fieldName, () => []);
          tags[fieldName]!.add(name);
        }
      }

      if (json["num_pages"] != null) {
        tags["Pages"] = ["${json["num_pages"]}"];
      }
      if (json["upload_date"] is num) {
        var dt = DateTime.fromMillisecondsSinceEpoch(
            (json["upload_date"] as num).toInt() * 1000);
        tags["时间".tl] = [timeToString(dt)];
      }

      bool favorite = (json["is_favorited"] == true) && logged;

      var thumbnails = <String>[];
      if (json["pages"] is List) {
        for (var p in json["pages"]) {
          if (p is! Map) continue;
          var path = (p["thumbnail"] ?? p["path"] ?? "").toString();
          if (path.isNotEmpty) {
            thumbnails.add(_resolveMediaUrl(path, _thumbHost));
          }
        }
      }

      var recommendations = <NhentaiComicBrief>[];
      var relRes = await get("$baseUrl/api/v2/galleries/$id/related");
      if (!relRes.error) {
        try {
          var relJson = jsonDecode(relRes.data);
          var rawRel =
              relJson is List ? relJson : (relJson["result"] as List? ?? []);
          recommendations = rawRel
              .whereType<Map<String, dynamic>>()
              .map(parseComicJson)
              .toList();
        } catch (_) {
          // non-fatal
        }
      }

      var token = _csrfTokenFromCookies();

      return Res(NhentaiComic(id, title, subTitle, cover, tags, favorite,
          thumbnails, recommendations, token));
    } catch (e, s) {
      LogManager.addLog(LogLevel.error, "Data Analyse", "$e\n$s");
      return Res(null, errorMessage: "Failed to Parse Data: $e");
    }
  }

  Future<Res<List<NhentaiComment>>> getComments(String id) async {
    var res = await get("$baseUrl/api/v2/galleries/$id/comments");
    if (res.error) {
      return Res.fromErrorRes(res);
    }
    try {
      var decoded = jsonDecode(res.data);
      var list = decoded is List ? decoded : (decoded["result"] as List? ?? []);
      var comments = <NhentaiComment>[];
      for (var c in list) {
        if (c is! Map) continue;
        var poster = (c["poster"] as Map?) ?? {};
        comments.add(NhentaiComment(
            (poster["username"] ?? "Unknown").toString(),
            _resolveMediaUrl((poster["avatar_url"] ?? "").toString(), _imageHost),
            (c["body"] ?? "").toString(),
            (c["post_date"] as num?)?.toInt() ?? 0));
      }
      return Res(comments);
    } catch (e, s) {
      LogManager.addLog(LogLevel.error, "Data Analyse", "$e\n$s");
      return Res(null, errorMessage: "Failed to Parse Data: $e");
    }
  }

  Future<Res<List<String>>> getImages(String id) async {
    var res = await get("$baseUrl/api/v2/galleries/$id");
    if (res.error) {
      return Res.fromErrorRes(res);
    }
    try {
      var galleryData = jsonDecode(res.data) as Map<String, dynamic>;
      var images = <String>[];
      for (var image in (galleryData["pages"] as List? ?? [])) {
        if (image is! Map) continue;
        var path = (image["path"] ?? "").toString();
        if (path.isNotEmpty) {
          images.add(_resolveMediaUrl(path, _imageHost));
        }
      }
      return Res(images);
    } catch (e, s) {
      LogManager.addLog(LogLevel.error, "Data Analyse", "$e\n$s");
      return Res(null, errorMessage: "Failed to Parse Data: $e");
    }
  }

  // 一页 25 个
  Future<Res<List<NhentaiComicBrief>>> getFavorites(int page) async {
    if (!logged) {
      return const Res(null, errorMessage: "login required");
    }
    var res = await get("$baseUrl/api/v2/favorites?page=$page");
    if (!res.error) {
      try {
        var json = jsonDecode(res.data);
        var comics = (json["result"] as List? ?? [])
            .whereType<Map<String, dynamic>>()
            .map(parseComicJson)
            .toList();
        var numPages = (json["num_pages"] as num?)?.toInt() ?? 1;
        return Res(comics, subData: numPages);
      } catch (_) {
        // fall through to HTML fallback
      }
    }
    res = await get("$baseUrl/favorites/?page=$page");
    if (res.error) {
      return Res.fromErrorRes(res);
    }
    try {
      var document = parse(res.data);
      var comics = document.querySelectorAll("div.gallery");
      var lastPagination = document
          .querySelector("section.pagination > a.last")
          ?.attributes["href"]
          ?.nums;
      return Res(
          removeNullValue(List.generate(
              comics.length, (index) => parseComic(comics[index]))),
          subData: lastPagination == null ? 1 : int.parse(lastPagination));
    } catch (e, s) {
      LogManager.addLog(LogLevel.error, "Data Analyse", "$e\n$s");
      return Res(null, errorMessage: "Failed to Parse Data: $e");
    }
  }

  Future<Res<bool>> favoriteComic(String id, String token) async {
    var csrf = token.isNotEmpty ? token : _csrfTokenFromCookies();
    var res = await post("$baseUrl/api/v2/galleries/$id/favorite", null, {
      "Referer": "$baseUrl/g/$id/",
      "X-Csrftoken": csrf,
      "X-Requested-With": "XMLHttpRequest"
    });
    if (res.error) {
      return Res.fromErrorRes(res);
    } else {
      return const Res(true);
    }
  }

  Future<Res<bool>> unfavoriteComic(String id, String token) async {
    var csrf = token.isNotEmpty ? token : _csrfTokenFromCookies();
    var res = await post("$baseUrl/api/v2/galleries/$id/unfavorite", null, {
      "Referer": "$baseUrl/g/$id/",
      "X-Csrftoken": csrf,
      "X-Requested-With": "XMLHttpRequest"
    });
    if (res.error) {
      return Res.fromErrorRes(res);
    } else {
      return const Res(true);
    }
  }

  Future<Res<List<NhentaiComicBrief>>> getCategoryComics(
      String path, int page, NhentaiSort sort) async {
    var parts = path.split('/').where((e) => e.isNotEmpty).toList();
    if (parts.length < 2) {
      return const Res([], subData: 0);
    }
    var type = parts[0];
    var name = Uri.decodeComponent(parts[1]);
    var query = '$type:"$name"';
    var res = await get(
        "$baseUrl/api/v2/search?query=${Uri.encodeComponent(query)}&page=$page${sort.value}");
    if (res.error) {
      return Res.fromErrorRes(res);
    }
    try {
      var json = jsonDecode(res.data);
      var comics = (json["result"] as List? ?? [])
          .whereType<Map<String, dynamic>>()
          .map(parseComicJson)
          .toList();
      var numPages = (json["num_pages"] as num?)?.toInt() ?? 1;

      Future.microtask(() {
        try {
          StateController.find<PreSearchController>().update();
        } catch (e) {
          //
        }
      });

      if (comics.isEmpty) {
        return const Res([], subData: 0);
      }

      return Res(comics, subData: numPages);
    } catch (e, s) {
      LogManager.addLog(LogLevel.error, "Data Analyse", "$e\n$s");
      return Res(null, errorMessage: "Failed to Parse Data: $e");
    }
  }
}

enum NhentaiSort {
  recent(""),
  popularToday("&sort=popular-today"),
  popularWeek("&sort=popular-week"),
  popularMonth("&sort=popular-month"),
  popularAll("&sort=popular");

  final String value;

  const NhentaiSort(this.value);

  static NhentaiSort fromValue(String value) {
    switch (value) {
      case "":
        return NhentaiSort.recent;
      case "&sort=popular-today":
        return NhentaiSort.popularToday;
      case "&sort=popular-week":
        return NhentaiSort.popularWeek;
      case "&sort=popular-month":
        return NhentaiSort.popularMonth;
      case "&sort=popular":
        return NhentaiSort.popularAll;
      default:
        return NhentaiSort.recent;
    }
  }
}
