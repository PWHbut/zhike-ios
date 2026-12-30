import Foundation
import CryptoKit

/// 真实教务客户端（强智 URP，湖北工业大学工程技术学院），
/// 协议与解析口径移植自安卓版 urp.py（已真机实证）：
/// 登录 GET /login -> GET /img/captcha.jpg -> POST /j_spring_security_check
/// （j_password = MD5(密码 + "{Urp602019}")）；数据接口 POST index/callback 回 JSON；
/// 考试为服务端渲染 HTML 表格；空闲教室校区/楼栋/today 会话机制。
/// actor 串行化全部请求：同一会话并行会互相污染（安卓版同口径）。
actor LiveAcademicService: AcademicService {
    /// 上次成功连上的教务地址与上次候选集合：每次请求都重新取候选
    /// （用户改备用地址立即生效），候选未变时优先用上次成功地址；
    /// 连接层失败自动切换下一个候选，GET/POST 同口径（见 request）。
    private var activeBase: String?
    private var lastCandidates: [String] = []
    private static let knownURLs = [
        "kb": "/student/courseSelect/thisSemesterCurriculum/index",
        "cj": "/student/integratedQuery/scoreQuery/allPassingScores/index",
        "js": "/student/teachingResources/freeClassroom/index",
        "ks": "/student/examinationManagement/examPlan/index"
    ]
    private let session: URLSession
    private var userID = ""
    private var indexCache: [String: String] = [:]

    init() {
        let config = URLSessionConfiguration.default
        config.httpCookieStorage = .shared
        config.httpShouldSetCookies = true
        config.timeoutIntervalForRequest = 15
        config.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
            "Accept": "text/html,application/json,*/*",
            "Accept-Encoding": "identity"   // 教务 gzip 流有损坏，要求明文（安卓同口径）
        ]
        session = URLSession(configuration: config)
    }

    // MARK: - 基础请求

    /// 发请求：每次重新取候选地址（改地址立即生效），按
    /// AcademicEndpoint.orderedCandidates 的顺序逐个尝试。
    /// 切换口径：仅连接层失败（连不上/域名解析失败/无网络/TLS/ATS 拦截，
    /// 即请求根本没送达服务器、未收到任何响应）才换下一个候选，GET 与
    /// 登录等 POST 同口径，不会重复提交；超时/连接中断这类「可能已送达」
    /// 的失败 POST 不切换、直接报错，GET 可切换重试。已收到 HTTP 响应
    /// （含错误状态码）视为该地址可达并记住，后续请求优先用它。
    /// 报错不写具体地址（默认地址不明文展示）。
    private func request(_ path: String, method: String = "GET",
                         query: [String: String] = [:],
                         form: [String: String]? = nil,
                         referer: String? = nil) async throws -> (Data, HTTPURLResponse) {
        let candidates = AcademicEndpoint.candidates
        let ordered = AcademicEndpoint.orderedCandidates(
            current: candidates, previous: lastCandidates, lastSuccessful: activeBase)
        if candidates != lastCandidates, !lastCandidates.isEmpty {
            // 地址刚被改动：旧地址抓的模块首页 HTML 不再可信，清掉重抓。
            indexCache.removeAll()
        }
        lastCandidates = candidates
        for base in ordered {
            do {
                let result = try await perform(base: base, path: path, method: method,
                                               query: query, form: form, referer: referer)
                activeBase = base
                return result
            } catch let error as AcademicError {
                throw error
            } catch {
                if Self.isConnectionFailure(error, method: method) {
                    continue   // 换下一个候选地址再试
                }
                if (error as? URLError)?.code == .timedOut {
                    throw AcademicError.network(
                        "连接教务系统超时，请检查网络后重试；若学校已更换地址，可在「更多 → 教务地址」填写新地址。")
                }
                throw AcademicError.network("教务系统暂时无法连接，请稍后重试")
            }
        }
        throw AcademicError.network(
            "无法连接教务系统。可能原因：夜间维护、仅限校园网/VPN 访问、或学校已更换地址。可在「更多 → 教务地址」填写新地址后重试。")
    }

    /// 对单个地址发一次请求；连接层错误原样抛出由 request 决定是否切换。
    private func perform(base: String, path: String, method: String,
                         query: [String: String], form: [String: String]?,
                         referer: String?) async throws -> (Data, HTTPURLResponse) {
        var comps = URLComponents(string: base + path)
        if !query.isEmpty {
            comps?.queryItems = query.sorted { $0.key < $1.key }
                .map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        guard let url = comps?.url else { throw AcademicError.network("地址无效") }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.setValue(base + "/login", forHTTPHeaderField: "Referer")
        if let referer { req.setValue(base + referer, forHTTPHeaderField: "Referer") }
        if let form {
            req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            req.httpBody = form.sorted { $0.key < $1.key }.map {
                "\($0.key)=\(Self.formEncode($0.value))"
            }.joined(separator: "&").data(using: .utf8)
        }
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw AcademicError.network("教务系统暂时无法连接，请稍后重试")
        }
        return (data, http)
    }

    /// 是否为可安全换地址重试的连接层失败（请求未送达、未收到响应）。
    /// 超时/连接中断无法确认服务器是否已处理：POST 不切换防重复提交，GET 可切换。
    static func isConnectionFailure(_ error: Error, method: String) -> Bool {
        guard let urlError = error as? URLError else { return false }
        switch urlError.code {
        case .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed,
             .notConnectedToInternet, .secureConnectionFailed,
             .appTransportSecurityRequiresSecureConnection:
            return true
        case .timedOut, .networkConnectionLost:
            return method == "GET"
        default:
            return false
        }
    }

    static func formEncode(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    static func md5Hex(_ string: String) -> String {
        Insecure.MD5.hash(data: Data(string.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func text(_ data: Data) -> String {
        String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .init(rawValue: CFStringConvertEncodingToNSStringEncoding(
                CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))))
            ?? ""
    }

    static func isLoginPage(_ html: String) -> Bool {
        html.contains("j_username") && (html.contains("j_password") || html.contains("j_spring_security_check"))
    }

    // MARK: - 登录

    func fetchCaptcha() async throws -> Data {
        _ = try await request("/login")
        for attempt in 0..<2 {
            let (data, http) = try await request("/img/captcha.jpg")
            let type = http.value(forHTTPHeaderField: "Content-Type") ?? ""
            if type.contains("image"), data.count > 100, Self.isImage(data) { return data }
            if attempt == 0 { _ = try? await request("/login") }
        }
        throw AcademicError.loginFailed("验证码获取失败，请重试")
    }

    static func isImage(_ data: Data) -> Bool {
        let b = [UInt8](data.prefix(4))
        return b.starts(with: [0xFF, 0xD8]) || b.starts(with: [0x89, 0x50, 0x4E, 0x47])
            || b.starts(with: [0x47, 0x49, 0x46]) || b.starts(with: [0x52, 0x49, 0x46, 0x46])
    }

    func login(username: String, password: String, captcha: String) async throws {
        let name = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !password.isEmpty else {
            throw AcademicError.loginFailed("账号或密码为空")
        }
        guard !captcha.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw AcademicError.loginFailed("请输入验证码")
        }
        let (data, http) = try await request("/j_spring_security_check", method: "POST", form: [
            "j_username": name,
            "j_password": Self.md5Hex(password + "{Urp602019}"),
            "j_captcha": captcha.trimmingCharacters(in: .whitespaces)
        ])
        let body = text(data)
        let finalURL = http.url?.absoluteString ?? ""
        if let code = Self.errorCode(in: finalURL) ?? Self.errorCode(in: body) {
            throw AcademicError.loginFailed(Self.loginErrorMessage(code: code, body: body))
        }
        if finalURL.contains("/login") || Self.isLoginPage(body) {
            throw AcademicError.loginFailed("账号、密码或验证码不正确")
        }
        userID = name
        indexCache.removeAll()
    }

    /// Face ID 解锁：取验证码 -> Vision OCR -> 登录，验证码错自动换图重试（最多 4 次）。
    func loginAutoCaptcha(username: String, password: String) async throws {
        var lastError: Error = AcademicError.loginFailed("验证码识别失败，请手动输入验证码登录")
        for _ in 0..<4 {
            let image = try await fetchCaptcha()
            // 置信度不足不硬猜，自动换一张验证码重试。
            guard let result = await CaptchaOCR.recognizeDetailed(imageData: image),
                  result.isReliable, result.code.count == 4 else {
                continue
            }
            let code = result.code
            do {
                try await login(username: username, password: password, captcha: code)
                return
            } catch let error as AcademicError {
                lastError = error
                if case .loginFailed(let message) = error, message.contains("验证码") {
                    continue
                }
                throw error
            }
        }
        throw lastError
    }

    static func errorCode(in string: String) -> String? {
        firstMatch(#"errorCode=([\w\-]+)"#, in: string)
    }

    static func loginErrorMessage(code: String, body: String) -> String {
        let mapping = [
            "badCaptcha": "验证码错误", "captchaError": "验证码错误", "invalidCaptcha": "验证码错误",
            "badCredentials": "学号或密码错误", "userNotFound": "学号不存在",
            "accountDisabled": "账号已被锁定，请稍后再试或联系教务处",
            "invalidSession": "会话已过期，请刷新验证码重试",
            "maxSessionsExceeded": "该账号在别处登录，请稍后再试"
        ]
        if let message = mapping[code] { return message }
        if let message = firstMatch(#"(?:alert|layer\.msg|msg)\(\s*["']([^"']{2,60})["']"#, in: body) {
            return message
        }
        return "登录失败（errorCode=\(code)），请检查账号密码与验证码"
    }

    // MARK: - 通用数据抓取（index/callback POST 回 JSON）

    private func loadIndex(_ kind: String) async throws -> String {
        if let cached = indexCache[kind] { return cached }
        guard let path = Self.knownURLs[kind] else { throw AcademicError.network("未知模块") }
        let (data, http) = try await request(path)
        let html = text(data)
        if http.statusCode >= 400 || Self.isLoginPage(html) {
            throw AcademicError.loginFailed("教务会话已失效，请重新登录")
        }
        indexCache[kind] = html
        return html
    }

    /// 学年/学期选项与默认选择（与安卓 _pick_term 同口径：学年取最后一项，
    /// 课表学期取第一项，成绩学期留空查全部）。
    static func pickTerm(html: String, kind: String) -> (xnm: String, xqm: String) {
        func options(_ ids: [String]) -> [(String, String, Bool)] {
            for id in ids {
                guard let select = firstMatch(
                    "<select[^>]+(?:id|name)=\"\(id)\"[\\s\\S]*?</select>", in: html, group: 0) else { continue }
                return allMatches(#"<option([^>]*)value="([^"]*)"[^>]*>([^<]*)"#, in: select)
                    .map { ($0[1], $0[2], $0[0].contains("selected")) }
            }
            return []
        }
        let xnms = options(["xnm_sel", "xnm"])
        let xqms = options(["xqm_sel", "xqm"])
        let xnm = xnms.first(where: { $0.2 })?.0 ?? xnms.last?.0 ?? ""
        let xqm = kind == "cj" ? "" : (xqms.first(where: { $0.2 })?.0 ?? xqms.first?.0 ?? "")
        return (xnm, xqm)
    }

    private func fetchJSON(kind: String, candidates: [String],
                           xnm: String, xqm: String) async throws -> Any {
        let indexPath = Self.knownURLs[kind] ?? "/"
        var lastError: Error = AcademicError.network("教务数据获取失败，请稍后重试")
        for path in candidates {
            do {
                let (data, http) = try await request(
                    path, method: "POST",
                    query: ["su": userID],
                    form: ["xnm": xnm, "xqm": xqm, "kclb": ""],
                    referer: indexPath)
                let body = text(data).trimmingCharacters(in: .whitespacesAndNewlines)
                if Self.isLoginPage(body) {
                    throw AcademicError.loginFailed("教务会话已失效，请重新登录")
                }
                guard http.statusCode == 200,
                      let json = try? JSONSerialization.jsonObject(with: data) else { continue }
                guard Self.isUseful(kind: kind, json: json) else {
                    // 接口回了空数据：记下可疑空结果，全部候选都空时如实报错
                    // 并保留本地缓存，不把空当成功清掉原有数据。
                    lastError = AcademicError.network(
                        "教务接口本次返回为空或数据不完整，已保留本地缓存，请稍后重试")
                    continue
                }
                return json
            } catch let error as AcademicError {
                if case .loginFailed = error { throw error }
                lastError = error
            }
        }
        throw lastError
    }

    static func isUseful(kind: String, json: Any) -> Bool {
        if let list = json as? [Any] { return !list.isEmpty }
        if let dict = json as? [String: Any] {
            if kind == "kb" {
                guard let xk = dict["xkxx"] as? [Any] else { return false }
                return xk.contains { item in
                    (item as? [String: Any])?.values.contains {
                        ($0 as? [String: Any])?.isEmpty == false
                    } ?? false
                }
            }
            return dict.values.contains { ($0 as? [Any])?.isEmpty == false }
        }
        return false
    }

    // MARK: - 课表 / 成绩

    func fetchCourses() async throws -> [Course] {
        let html = try await loadIndex("kb")
        let term = Self.pickTerm(html: html, kind: "kb")
        let dir = "/student/courseSelect/thisSemesterCurriculum"
        let json = try await fetchJSON(
            kind: "kb",
            candidates: ["\(dir)/ajaxStudentSchedule/callback", Self.knownURLs["kb"]!, "\(dir)/callback"],
            xnm: term.xnm, xqm: term.xqm)
        let courses = Self.parseCourses(json)
        if courses.isEmpty { throw AcademicError.network("课表为空或解析失败，请稍后重试") }
        return courses
    }

    func fetchGrades() async throws -> [Grade] {
        let html = try await loadIndex("cj")
        let term = Self.pickTerm(html: html, kind: "cj")
        let dir = "/student/integratedQuery/scoreQuery/allPassingScores"
        let json = try await fetchJSON(
            kind: "cj",
            candidates: ["\(dir)/callback", Self.knownURLs["cj"]!],
            xnm: term.xnm, xqm: term.xqm)
        let grades = Self.parseGrades(json)
        // 原有成绩非空、本次解析为空：视为接口异常，抛错让上层保留缓存并提示，
        // 不把空结果当成功清掉成绩；首次登录本无缓存时空结果照常返回。
        if grades.isEmpty, Self.cachedCounts(for: userID).grades > 0 {
            throw AcademicError.network("成绩接口本次返回为空，已保留本地缓存，请稍后重试")
        }
        return grades
    }

    /// 本地缓存里该学号原有的成绩/考试条数（只读 AppState 的缓存快照，
    /// 键与结构须与 AppState.Cache 对齐；缓存归属学号不符/旧版无归属时
    /// 不计，避免换账号后拿别人的缓存条数误判空结果）。
    private struct CachedSnapshot: Decodable {
        var grades: [Grade]
        var exams: [Exam]
        var username: String?
    }

    static func cachedCounts(for username: String) -> (grades: Int, exams: Int) {
        guard !username.isEmpty,
              let data = UserDefaults.standard.data(forKey: "zk.cache.v1"),
              let snapshot = try? JSONDecoder().decode(CachedSnapshot.self, from: data),
              snapshot.username == username else { return (0, 0) }
        return (snapshot.grades.count, snapshot.exams.count)
    }

    static func parseCourses(_ json: Any) -> [Course] {
        var rows: [[String: Any]] = []
        if let dict = json as? [String: Any], let xk = dict["xkxx"] as? [Any] {
            for item in xk {
                guard let item = item as? [String: Any] else { continue }
                if item["courseName"] != nil || item["timeAndPlaceList"] != nil {
                    rows.append(item)
                } else {
                    rows.append(contentsOf: item.values.compactMap { $0 as? [String: Any] })
                }
            }
        }
        if rows.isEmpty { rows = extractList(json) }
        var out: [Course] = []
        var colorByName: [String: Int] = [:]
        for row in rows {
            let name = string(row["courseName"])
            guard !name.isEmpty else { continue }
            if colorByName[name] == nil { colorByName[name] = colorByName.count }
            let teacher = string(row["attendClassTeacher"]).trimmingCharacters(in: .whitespaces)
            let places = (row["timeAndPlaceList"] as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
            if places.isEmpty {
                out.append(Course(id: "\(name)|unscheduled|\(out.count)", name: name, teacher: teacher,
                                  room: "", weekday: 0, startPeriod: 0, endPeriod: 0,
                                  weeks: "", colorIndex: colorByName[name] ?? 0))
                continue
            }
            for place in places {
                let start = int(place["classSessions"])
                let count = int(place["continuingSession"])
                let room = [string(place["teachingBuildingName"]), string(place["classroomName"])]
                    .filter { !$0.isEmpty }.joined(separator: " ")
                out.append(Course(
                    id: "\(name)|\(int(place["classDay"]))|\(start)|\(out.count)",
                    name: string(place["coureName"]).isEmpty ? name : string(place["coureName"]),
                    teacher: teacher, room: room,
                    weekday: int(place["classDay"]),
                    startPeriod: start,
                    endPeriod: start > 0 && count > 0 ? start + count - 1 : start,
                    weeks: string(place["weekDescription"]),
                    colorIndex: colorByName[name] ?? 0))
            }
        }
        return out
    }

    static func parseGrades(_ json: Any) -> [Grade] {
        var out: [Grade] = []
        func append(_ c: [String: Any]) {
            let name = string(c["courseName"])
            guard !name.isEmpty else { return }
            let year = string(c["academicYearCode"])
            let termCode = string(c["termCode"])
            let termLabel = ["1": "第1学期", "3": "第1学期", "2": "第2学期",
                             "12": "第2学期", "16": "第3学期"][termCode] ?? ""
            let term = [year.isEmpty ? "" : "\(year)-\(Int(year).map { $0 + 1 } ?? 0)", termLabel]
                .filter { !$0.isEmpty }.joined(separator: " ")
            // 等级制成绩（优秀/良好等）无数字分：保留等级名（gradeName 优先，
            // 其次 cj 本身的非数字文本），score 只作占位并标注无数字分，
            // 界面显示等级名/--、加权平均排除，不编造分数也不显示 0 分。
            let numericScore = double(c["cj"])
            var level = string(c["gradeName"]).trimmingCharacters(in: .whitespaces)
            if level.isEmpty, numericScore == nil {
                level = string(c["cj"]).trimmingCharacters(in: .whitespaces)
            }
            out.append(Grade(id: "\(name)|\(year)|\(termCode)|\(out.count)",
                             courseName: name,
                             score: numericScore ?? 0,
                             credit: double(c["credit"]) ?? 0,
                             term: term,
                             gradeLevel: numericScore == nil && !level.isEmpty ? level : nil,
                             hasNumericScore: numericScore != nil))
        }
        if let dict = json as? [String: Any], let groups = dict["lnList"] as? [Any] {
            for group in groups {
                guard let group = group as? [String: Any],
                      let list = group["cjList"] as? [Any] else { continue }
                list.compactMap { $0 as? [String: Any] }.forEach(append)
            }
        }
        if out.isEmpty { extractList(json).forEach(append) }
        return out
    }

    static func extractList(_ json: Any) -> [[String: Any]] {
        if let list = json as? [Any] { return list.compactMap { $0 as? [String: Any] } }
        if let dict = json as? [String: Any] {
            for key in ["kbList", "items", "rows", "data", "list", "records", "cjList", "result", "datas", "value"] {
                if let list = dict[key] as? [Any], !list.isEmpty {
                    return list.compactMap { $0 as? [String: Any] }
                }
                if let inner = dict[key] as? [String: Any] {
                    let found = extractList(inner)
                    if !found.isEmpty { return found }
                }
            }
            for value in dict.values {
                if let list = value as? [Any], !list.isEmpty,
                   list.first is [String: Any] {
                    return list.compactMap { $0 as? [String: Any] }
                }
            }
        }
        return []
    }

    // MARK: - 考试（服务端渲染 HTML 表格）

    func fetchExams() async throws -> [Exam] {
        let path = Self.knownURLs["ks"]!
        let (data, http) = try await request(path)
        let html = text(data)
        if http.statusCode >= 400 || Self.isLoginPage(html) {
            throw AcademicError.loginFailed("教务会话已失效，请重新登录后查看考试安排")
        }
        let exams = Self.parseExams(html)
        // 原有考试非空、本次为空：抛错保留缓存并提示，不清掉已有安排；
        // 本无缓存时空结果是正常空态（如暂无考试），照常返回。
        if exams.isEmpty, Self.cachedCounts(for: userID).exams > 0 {
            throw AcademicError.network("考试接口本次返回为空，已保留本地缓存，请稍后重试")
        }
        return exams
    }

    static func parseExams(_ html: String) -> [Exam] {
        if let alert = firstMatch(#"class="alert[^"]*"[^>]*>([\s\S]{0,300}?)</div>"#, in: html),
           alert.contains("还没有") || alert.contains("暂无") {
            return []
        }
        var exams: [Exam] = []
        for table in allMatches(#"<table[^>]*>([\s\S]*?)</table>"#, in: html) {
            let headers = allMatches(#"<th[^>]*>([\s\S]*?)</th>"#, in: table[0]).map { cleanCell($0[0]) }
            guard !headers.isEmpty else { continue }
            for row in allMatches(#"<tr[^>]*>([\s\S]*?)</tr>"#, in: table[0]) {
                let cells = allMatches(#"<td[^>]*>([\s\S]*?)</td>"#, in: row[0]).map { cleanCell($0[0]) }
                guard cells.count >= 2, cells.contains(where: { !$0.isEmpty }) else { continue }
                var fields: [String: String] = [:]
                for (index, cell) in cells.enumerated() {
                    fields[index < headers.count && !headers[index].isEmpty ? headers[index] : "列\(index)"] = cell
                }
                if let exam = exam(from: fields, index: exams.count) { exams.append(exam) }
            }
        }
        return exams.sorted { $0.date < $1.date }
    }

    static func exam(from fields: [String: String], index: Int) -> Exam? {
        func pick(_ keywords: [String]) -> String {
            for (key, value) in fields where keywords.contains(where: { key.contains($0) }) && !value.isEmpty {
                return value
            }
            return ""
        }
        let name = pick(["课程", "科目", "名称", "考试"])
        let timeText = fields.values.first {
            $0.range(of: #"\d{4}[-/年]\d{1,2}[-/月]\d{1,2}"#, options: .regularExpression) != nil
        } ?? ""
        guard !name.isEmpty, let date = parseExamDate(timeText) else { return nil }
        return Exam(id: "\(name)|\(timeText)|\(index)", courseName: name, date: date,
                    room: pick(["地点", "教室", "考场"]), seat: pick(["座位", "座号"]))
    }

    static func parseExamDate(_ text: String) -> Date? {
        guard let match = allMatches(
            #"(\d{4})[-/年](\d{1,2})[-/月](\d{1,2})(?:日)?\s*(?:(\d{1,2})[:：](\d{2}))?"#,
            in: text).first else { return nil }
        var comps = DateComponents()
        comps.year = Int(match[0]); comps.month = Int(match[1]); comps.day = Int(match[2])
        comps.hour = Int(match[3]) ?? 9; comps.minute = Int(match[4]) ?? 0
        comps.timeZone = TimeZone(identifier: "Asia/Shanghai")
        return Calendar(identifier: .gregorian).date(from: comps)
    }

    // MARK: - 空闲教室（校区 -> 楼栋 -> 会话内 position -> today/1）

    func fetchFreeRooms() async throws -> [FreeRoom] {
        let base = "/student/teachingResources/freeClassroom"
        let campuses = try await ajaxList(path: "\(base)/queryCodeCampusList", method: "POST")
        guard !campuses.isEmpty else {
            throw AcademicError.loginFailed("未获取到校区列表，教务会话可能已失效，请重新登录")
        }
        var rooms: [FreeRoom] = []
        var errors: [String] = []
        var buildingCount = 0          // 拿到的楼栋总数
        var succeededQueries = 0       // 成功查到空闲数据的楼栋数
        for campus in campuses {
            let campusNumber = Self.string(campus["campusNumber"])
            guard !campusNumber.isEmpty else { continue }
            let buildings: [[String: Any]]
            do {
                buildings = try await ajaxList(
                    path: "\(base)/queryCodeTeaBuildingList", method: "GET",
                    query: ["xqh": campusNumber])
            } catch let error as AcademicError {
                if case .loginFailed = error { throw error }
                // 楼栋列表失败不再吞掉：记下原因，其余校区继续，
                // 全部失败时在下面抛错保留缓存，不显示成「暂无数据」。
                errors.append(error.localizedDescription)
                continue
            }
            buildingCount += buildings.count
            for building in buildings {
                let buildingNumber: String
                if let id = building["id"] as? [String: Any] {
                    buildingNumber = Self.string(id["teachingBuildingNumber"])
                } else {
                    buildingNumber = Self.string(building["id"])
                }
                guard !buildingNumber.isEmpty else { continue }
                let buildingName = Self.string(building["teachingBuildingName"])
                do {
                    // 状态基于会话：先 POST position 写进会话，再 GET today/{节次}。
                    _ = try await request("\(base)/today", method: "POST",
                                          form: ["position": "\(campusNumber)_\(buildingNumber)",
                                                 "xqm": campusNumber],
                                          referer: "\(base)/index")
                    let (data, _) = try await request("\(base)/today/1", query: ["dayplus": "0"],
                                                      referer: "\(base)/today")
                    let body = text(data)
                    if Self.isLoginPage(body) || body.trimmingCharacters(in: .whitespaces).hasPrefix("<") {
                        throw AcademicError.loginFailed("教务会话已失效，请重新登录")
                    }
                    guard let json = try? JSONSerialization.jsonObject(with: data) else {
                        errors.append("空闲教室接口返回异常，请稍后重试")
                        continue
                    }
                    succeededQueries += 1
                    rooms.append(contentsOf: Self.parseFreeRooms(json, fallbackBuilding: buildingName))
                } catch let error as AcademicError {
                    if case .loginFailed = error { throw error }
                    errors.append(error.localizedDescription)
                }
            }
        }
        // 全失败抛错保留缓存：楼栋列表全失败/一栋都没拿到，或每栋查询都失败，
        // 都不能把空数组当成功清掉缓存、显示成暂无数据。
        if buildingCount == 0 {
            throw AcademicError.network(
                errors.first ?? "未获取到教学楼列表，空闲教室数据暂不可用，请稍后重试")
        }
        if succeededQueries == 0 {
            throw AcademicError.network(
                errors.first ?? "空闲教室数据暂不可用，请稍后重试")
        }
        // 至少一栋查成功且结果为空，才是真的暂无空闲教室。
        return rooms
    }

    private func ajaxList(path: String, method: String,
                          query: [String: String] = [:]) async throws -> [[String: Any]] {
        let (data, http) = try await request(path, method: method, query: query,
                                             form: method == "POST" ? [:] : nil,
                                             referer: "/student/teachingResources/freeClassroom/today")
        let body = text(data)
        if Self.isLoginPage(body) || body.trimmingCharacters(in: .whitespaces).hasPrefix("<") {
            throw AcademicError.loginFailed("教务会话已失效，请重新登录")
        }
        guard http.statusCode < 400,
              let json = try? JSONSerialization.jsonObject(with: data) else {
            throw AcademicError.network("空闲教室接口返回异常（HTTP \(http.statusCode)）")
        }
        if let list = json as? [Any] { return list.compactMap { $0 as? [String: Any] } }
        if let dict = json as? [String: Any] {
            for key in ["list", "data", "rows"] {
                if let list = dict[key] as? [Any] {
                    return list.compactMap { $0 as? [String: Any] }
                }
            }
        }
        return []
    }

    static func parseFreeRooms(_ json: Any, fallbackBuilding: String) -> [FreeRoom] {
        guard let dict = json as? [String: Any],
              let groups = dict["spareroomObjList"] as? [Any] else { return [] }
        var out: [FreeRoom] = []
        for group in groups {
            guard let group = group as? [String: Any] else { continue }
            let building = string(group["acmcBuildingName"]).isEmpty
                ? fallbackBuilding : string(group["acmcBuildingName"])
            let items = (group["claroom"] as? [Any])?.compactMap { $0 as? [String: Any] } ?? []
            for item in items {
                let room = string(item["classroom"]).isEmpty
                    ? string(item["classroomName"]) : string(item["classroom"])
                guard !room.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
                // 接口按节次口径查询（today/{节次}），文案如实写明非全天空闲，
                // 不写「今日空闲」误导为全天都空。
                out.append(FreeRoom(id: "\(building)|\(room)|\(out.count)",
                                    building: building, room: room,
                                    capacity: int(item["classNumberOfSeats"]),
                                    freePeriods: "今日节次口径空闲，非全天"))
            }
        }
        return out
    }

    // MARK: - 教务通知 / 个人信息 / 四六级（安卓 urp.py 同端点口径）

    /// 通知列表：POST /main/showNotice 回 JSON 数组 [id,标题,日期,序号]；
    /// 全量上限 200 去重（安卓口径），标题被服务端损坏含问号时逐条拉详情修正
    /// （串行、只修前 30 条，安卓同口径但不并发抢会话）。
    func fetchNotices() async throws -> [AcademicNotice] {
        let (data, http) = try await request("/main/showNotice", method: "POST",
                                             form: [:], referer: "/index")
        let body = text(data)
        if http.statusCode >= 400 || Self.isLoginPage(body) {
            throw AcademicError.loginFailed("教务会话已失效，请重新登录后查看通知")
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) else {
            throw AcademicError.network("通知接口返回异常（非 JSON），已保留本地通知")
        }
        var notices = Self.parseNotices(json)
        for index in notices.indices.prefix(30) where notices[index].title.contains("?") {
            if let detail = try? await fetchNoticeDetail(id: notices[index].id),
               !detail.title.isEmpty {
                notices[index].title = detail.title
                if notices[index].dateText.isEmpty { notices[index].dateText = detail.dateText }
            }
        }
        return Array(notices.prefix(200))
    }

    static func parseNotices(_ json: Any) -> [AcademicNotice] {
        guard let arr = json as? [Any] else { return [] }
        var seen = Set<String>()
        var out: [AcademicNotice] = []
        for item in arr {
            let notice: AcademicNotice?
            if let row = item as? [Any], row.count >= 3 {
                notice = AcademicNotice(id: string(row[0]),
                                        title: string(row[1]).trimmingCharacters(in: .whitespaces),
                                        dateText: string(row[2]))
            } else if let dict = item as? [String: Any] {
                let nid = string(dict["msgId"]).isEmpty ? string(dict["id"]) : string(dict["msgId"])
                let title = string(dict["title"]).isEmpty ? string(dict["msgTitle"]) : string(dict["title"])
                notice = nid.isEmpty || title.isEmpty ? nil
                    : AcademicNotice(id: nid, title: title.trimmingCharacters(in: .whitespaces),
                                     dateText: string(dict["publishDate"]).isEmpty
                                         ? string(dict["date"]) : string(dict["publishDate"]))
            } else { notice = nil }
            guard let notice, !notice.title.isEmpty, seen.insert(notice.id).inserted else { continue }
            out.append(notice)
        }
        return out
    }

    /// 通知正文：POST /main/showNoticeDetail，tznr 为 HTML 正文（去标签纯文本展示）。
    func fetchNoticeDetail(id: String) async throws -> AcademicNotice {
        let (data, http) = try await request("/main/showNoticeDetail", method: "POST",
                                             form: ["msgId": id], referer: "/index")
        let body = text(data)
        if http.statusCode >= 400 || Self.isLoginPage(body) {
            throw AcademicError.loginFailed("教务会话已失效，请重新登录后查看通知")
        }
        guard let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw AcademicError.network("通知正文返回异常，请稍后重试")
        }
        let row = dict["data"] as? [Any] ?? []
        func cell(_ i: Int) -> String { i < row.count ? Self.string(row[i]).trimmingCharacters(in: .whitespaces) : "" }
        return AcademicNotice(id: id, title: cell(1), dateText: cell(4),
                              body: Self.cleanCell(Self.string(dict["tznr"])),
                              attachment: cell(7))
    }

    /// 个人信息：学籍卡片多候选路径（安卓 PROFILE_PATHS），取字段最多的一页；
    /// 敏感标签（学号/身份证/手机/邮箱/家庭等）标记回掩。
    func fetchProfile() async throws -> [ProfileField] {
        let paths = ["/student/integratedQuery/scoreQuery/scholasticInfo",
                     "/student/rollManagement/rollInfo/index",
                     "/student/rollManagement/personalInfo/index",
                     "/student/rollManagement/rollCard/index",
                     "/student/rollManagement/studentInfo/index"]
        var best: [ProfileField] = []
        var sessionExpired = false
        for path in paths {
            do {
                let (data, http) = try await request(path)
                let html = text(data)
                if http.statusCode >= 400 { continue }
                if Self.isLoginPage(html) { sessionExpired = true; continue }
                let fields = Self.parseProfileFields(html)
                if fields.count > best.count { best = fields }
                if best.count >= 8 { break }
            } catch let error as AcademicError {
                if case .loginFailed = error { sessionExpired = true }
            }
        }
        if best.isEmpty {
            if sessionExpired { throw AcademicError.loginFailed("教务会话已失效，请重新登录") }
            throw AcademicError.network("个人信息暂未取到，请稍后重试")
        }
        return best
    }

    static func parseProfileFields(_ html: String) -> [ProfileField] {
        let sensitiveKeys = ["学号", "身份证", "手机", "电话", "邮箱", "家庭", "住址", "地址", "QQ", "微信"]
        var seen = Set<String>()
        var out: [ProfileField] = []
        // 表格行「标签：值」与 th/td、dt/dd、label/span 常见结构统一按单元格对提取。
        for row in allMatches(#"<tr[^>]*>([\s\S]*?)</tr>"#, in: html) {
            let cells = allMatches(#"<t[dh][^>]*>([\s\S]*?)</t[dh]>"#, in: row[0])
                .map { cleanCell($0[0]) }.filter { !$0.isEmpty }
            var i = 0
            while i + 1 < cells.count {
                let label = cells[i].replacingOccurrences(of: "：", with: "")
                    .replacingOccurrences(of: ":", with: "")
                    .trimmingCharacters(in: .whitespaces)
                let value = cells[i + 1].trimmingCharacters(in: .whitespaces)
                if label.count <= 12, !value.isEmpty, value != label,
                   seen.insert(label).inserted {
                    out.append(ProfileField(
                        label: label, value: value,
                        sensitive: sensitiveKeys.contains { label.contains($0) }))
                }
                i += 2
            }
        }
        return out
    }

    /// 四六级：cetGrade 服务端渲染表格，行转字段对展示。
    func fetchCET() async throws -> [ProfileField] {
        let path = "/student/examinationManagement/cetGrade/index"
        let (data, http) = try await request(path)
        let html = text(data)
        if http.statusCode >= 400 || Self.isLoginPage(html) {
            throw AcademicError.loginFailed("教务会话已失效，请重新登录后查看四六级成绩")
        }
        var out: [ProfileField] = []
        for table in Self.allMatches(#"<table[^>]*>([\s\S]*?)</table>"#, in: html) {
            let headers = Self.allMatches(#"<th[^>]*>([\s\S]*?)</th>"#, in: table[0])
                .map { Self.cleanCell($0[0]) }
            for row in Self.allMatches(#"<tr[^>]*>([\s\S]*?)</tr>"#, in: table[0]) {
                let cells = Self.allMatches(#"<td[^>]*>([\s\S]*?)</td>"#, in: row[0])
                    .map { Self.cleanCell($0[0]) }
                guard cells.contains(where: { !$0.isEmpty }) else { continue }
                let label = cells.first(where: { !$0.isEmpty }) ?? "等级考试"
                let detail = cells.enumerated().compactMap { index, cell -> String? in
                    guard !cell.isEmpty, index > 0 else { return nil }
                    let head = index < headers.count && !headers[index].isEmpty ? headers[index] + " " : ""
                    return head + cell
                }.joined(separator: " · ")
                out.append(ProfileField(label: label, value: detail.isEmpty ? "—" : detail))
            }
        }
        return out
    }

    // MARK: - 培养方案修读树 / 选课只读池（安卓 urp.py 同口径，只读）

    /// 培养方案：主源 planCompletion「培养方案课程修读情况」树
    /// （安卓实证裸地址带会话直达）。整页解析不出时，限量跟随同模块
    /// 子页/脚本挖到的只读地址，再试同模块 callback 查询；全部失败
    /// 抛错由上层保留本地派生并标注，绝不编造计划全集。
    func fetchTrainingPlan() async throws -> TrainingPlanSnapshot {
        let known = "/student/integratedQuery/planCompletion/index"
        let source = "教务培养方案修读情况"
        let (data, http) = try await request(known)
        let html = text(data)
        if Self.isLoginPage(html) {
            throw AcademicError.loginFailed("教务会话已失效，请重新登录后查看培养方案")
        }
        if http.statusCode < 400,
           var snapshot = parsePlan(data, source: source) {
            snapshot.fetchedAt = Date()
            return snapshot
        }
        // 子页/脚本地址限量跟随（只读 GET，同模块路径才跟，防误入他处）。
        var extraPaths: [String] = []
        for path in Self.planSublinkPaths(html: html, basePath: known)
        where !extraPaths.contains(path) && path != known {
            extraPaths.append(path)
            if extraPaths.count >= 8 { break }
        }
        for path in extraPaths {
            guard let (subData, subHTTP) = try? await request(path, referer: known),
                  subHTTP.statusCode < 400,
                  !Self.isLoginPage(text(subData)) else { continue }
            if var snapshot = parsePlan(subData, source: source) {
                snapshot.fetchedAt = Date()
                return snapshot
            }
        }
        // 同模块 callback 只读查询（与课表/成绩同形态：xnm/xqm 表单回 JSON）。
        let term = Self.pickTerm(html: html, kind: "wc")
        if let (cbData, cbHTTP) = try? await request(
            "/student/integratedQuery/planCompletion/callback", method: "POST",
            query: ["su": userID],
            form: ["xnm": term.xnm, "xqm": term.xqm, "kclb": ""],
            referer: known),
           cbHTTP.statusCode == 200,
           !Self.isLoginPage(text(cbData)),
           var snapshot = parsePlan(cbData, source: source) {
            snapshot.fetchedAt = Date()
            return snapshot
        }
        throw AcademicError.network(
            "培养方案修读树本次未取到（接口未开放或页面形态变化），已保留本地派生")
    }

    /// 培养页解析：先按 JSON/UTF-8 试，失败再按教务编码（GB18030
    /// 兜底，见 text）解码成 HTML 试，不因编码丢掉整棵树。
    private func parsePlan(_ data: Data, source: String) -> TrainingPlanSnapshot? {
        TrainingPlanParser.parse(data: data, source: source)
            ?? TrainingPlanParser.parse(html: text(data), source: source)
    }

    /// 从培养页提取同模块子页/脚本只读地址：href 与脚本字符串里
    /// 含 planCompletion 的站内路径，去重保序；外链/脚本文件不跟。
    static func planSublinkPaths(html: String, basePath: String) -> [String] {
        var out: [String] = []
        let patterns = [#"href\s*=\s*["']([^"']+)["']"#,
                        #"["'](/student/[^"']*planCompletion[^"']*)["']"#]
        for pattern in patterns {
            for match in allMatches(pattern, in: html) {
                guard let raw = match.first else { continue }
                let lowered = raw.lowercased()
                guard lowered.contains("plancompletion"),
                      !lowered.contains(".js"), !lowered.contains(".css"),
                      !lowered.hasPrefix("javascript:"), !lowered.hasPrefix("#")
                else { continue }
                var path = raw
                if lowered.hasPrefix("http://") || lowered.hasPrefix("https://") {
                    guard let comps = URLComponents(string: raw) else { continue }
                    path = comps.path
                    if let query = comps.query, !query.isEmpty {
                        path += "?\(query)"
                    }
                } else if !path.hasPrefix("/") {
                    let dir = (basePath as NSString).deletingLastPathComponent
                    path = dir + "/" + path
                }
                if !out.contains(path) { out.append(path) }
            }
        }
        return out
    }

    /// 选课可选课程池（只读，安卓 POOL_CANDIDATES 同口径）：常见入口
    /// 逐个试，只发 GET 查询、不代选不提交；拿不到回 available=false
    /// 并注明原因（not_open/network），上层改走本地推导并标注。
    func fetchCoursePool() async throws -> CoursePoolSnapshot {
        let candidates = ["/student/courseSelect/courseSelect/index",
                          "/student/courseSelect/freeCourse/index",
                          "/student/courseSelect/elective/index"]
        var lastReason = "network"
        for path in candidates {
            let data: Data
            let http: HTTPURLResponse
            do {
                (data, http) = try await request(path)
            } catch let error as AcademicError {
                if case .loginFailed = error { throw error }
                // 同一教务地址连不上，换路径也一样，停在这里如实标注。
                lastReason = "network"
                break
            }
            let body = text(data)
            if http.statusCode == 401 || http.statusCode == 403
                || Self.isLoginPage(body) {
                throw AcademicError.loginFailed("教务会话已失效，请重新登录后查看选课")
            }
            guard http.statusCode < 400 else {
                lastReason = "not_open"
                continue
            }
            var courses: [SelectionCourse] = []
            if let json = try? JSONSerialization.jsonObject(with: data) {
                courses = CoursePoolParser.parse(jsonObject: json)
            }
            if courses.isEmpty {
                courses = CoursePoolParser.parse(html: body)
            }
            if !courses.isEmpty {
                return CoursePoolSnapshot(available: true, courses: courses,
                                          source: "教务选课接口（只读）",
                                          fetchedAt: Date())
            }
            lastReason = "not_open"
        }
        return CoursePoolSnapshot(available: false, reason: lastReason,
                                  source: "教务选课接口（只读）",
                                  fetchedAt: Date())
    }

    // MARK: - 通用解析工具

    static func string(_ value: Any?) -> String {
        switch value {
        case let string as String: return string
        case let number as NSNumber: return number.stringValue
        default: return ""
        }
    }

    static func int(_ value: Any?) -> Int {
        if let number = value as? NSNumber { return number.intValue }
        return Int(string(value)) ?? 0
    }

    static func double(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue }
        return Double(string(value))
    }

    static func cleanCell(_ html: String) -> String {
        var text = html.replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
        return text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// 返回全部匹配的捕获组（每组一个数组，不含整段匹配）。
    static func allMatches(_ pattern: String, in string: String) -> [[String]] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else {
            return []
        }
        let range = NSRange(string.startIndex..., in: string)
        return regex.matches(in: string, range: range).map { match in
            (1..<match.numberOfRanges).map { index in
                guard let range = Range(match.range(at: index), in: string) else { return "" }
                return String(string[range])
            }
        }
    }

    static func firstMatch(_ pattern: String, in string: String, group: Int = 1) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]),
              let match = regex.firstMatch(in: string, range: NSRange(string.startIndex..., in: string)),
              group < match.numberOfRanges,
              let range = Range(match.range(at: group), in: string) else { return nil }
        return String(string[range])
    }
}
