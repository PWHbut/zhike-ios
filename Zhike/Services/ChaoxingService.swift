import Foundation
import Security

// MARK: - 学习通（只读 + 手动签到）
// 边界（硬性）：只读课程/作业/通知/签到活动；写操作只有用户本人当次
// 明确调用 manualSign 的一次签到提交。绝不自动答题、代签、刷视频/任务
// 点、伪造定位；签到码/手势/验证码/二维码内容全部由用户当场提供，
// 本服务不从活动详情等接口读取口令字段自动填充（详情只读类型判定
// 标记，人脸类直接拒绝并提示去学习通）。Cookie 只存 Keychain。
// 端点与参数构造照安卓 chaoxing.py 校准口径（见各处注释）。

enum ChaoxingError: LocalizedError {
case notBound
case sessionExpired
case rateLimited
case message(String)

var errorDescription: String? {
switch self {
case.notBound:
return "尚未绑定学习通，请先扫码登录"
case.sessionExpired:
return "学习通登录已失效，请重新扫码登录（上次数据已保留）"
case.rateLimited:
return "学习通暂时限流，请稍后再试（上次数据已保留）"
case.message(let text):
return text
}
}
}

actor ChaoxingService {
static let shared = ChaoxingService()

// 端点（安卓 chaoxing.py 常量区 / QRLogin / build_sign_params 口径）
private enum Endpoint {
static let passport = "https://passport2.chaoxing.com"
static let courseList = "https://mooc1-2.chaoxing.com/mooc-ans/visit/courselistdata"
static let courseEnter = "https://mooc1-2.chaoxing.com/mooc-ans/visit/stucoursemiddle"
static let workList = "https://mooc1.chaoxing.com/mooc2/work/list"
static let notices = "https://mooc2-ans.chaoxing.com/mooc2-ans/mycourse/coursenotices"
static let activeList = "https://mobilelearn.chaoxing.com/v2/apis/active/student/activelist"
static let activePage = "https://mobilelearn.chaoxing.com/page/active/stuActiveList"
static let signDetail = "https://mobilelearn.chaoxing.com/newsign/signDetail"
static let signPre = "https://mobilelearn.chaoxing.com/newsign/preSign"
static let signSubmit = "https://mobilelearn.chaoxing.com/pptSign/stuSignajax"
static let signAnalysis = "https://mobilelearn.chaoxing.com/pptSign/analysis"
static let signAnalysis2 = "https://mobilelearn.chaoxing.com/pptSign/analysis2"
static let photoUpload = "https://pan-yz.chaoxing.com/upload"
}

private static let userAgent =
"Mozilla/5.0 (Windows NT 10.0; Win64; x64) "
+ "AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0 Safari/537.36"
private static let keychainService = "com.zhike.app.chaoxing"
private static let qrTTL: TimeInterval = 300 // 二维码约 5 分钟有效（安卓 QR_TTL_S）

private let session: URLSession
private var boundCookies: [(String, String)]?
private var qrCookies: [(String, String)] = []
private var qrUUID = ""
private var qrEnc = ""
private var qrStartedAt: Date?
private var fidCache: String?
private var lastRequestAt: Date?

// actor 在 await 处可重入；用这把简单互斥锁保证请求真正串行。
private var operationBusy = false
private var operationWaiters: [CheckedContinuation<Void, Never>] = []

init() {
let config = URLSessionConfiguration.ephemeral
config.timeoutIntervalForRequest = 15
config.timeoutIntervalForResource = 15
config.httpCookieStorage = nil // Cookie 手工管理并只存 Keychain
config.httpShouldSetCookies = false
session = URLSession(configuration: config)
}

/// 是否已绑定（Keychain 里有学习通 Cookie）。
nonisolated var isBound: Bool {
guard let cookie = ChaoxingKeychain.load(service: Self.keychainService,
account: "cookie") else { return false}
return !cookie.isEmpty
}

/// 解除绑定：清 Keychain 与内存 Cookie。
func unbind() async {
await acquire()
defer { release()}
boundCookies = nil
ChaoxingKeychain.delete(service: Self.keychainService, account: "cookie")
}

// MARK: - 扫码登录（passport2，照安卓 QRLogin）

/// 拉起登录页 + 二维码，返回二维码图片数据（PNG/JPEG/GIF）。
/// 登录页、二维码图、状态轮询共用同一组会话 Cookie（内存）。
func startQRLogin() async throws -> Data {
await acquire()
defer { release()}
qrCookies = []
qrUUID = ""
qrEnc = ""
qrStartedAt = nil

let page = try await perform(
makeRequest(Endpoint.passport + "/login", query: [
("fid", "-1"), ("newversion", "true"),
("refer", "https://i.mooc.chaoxing.com/space/index")
]), jar: .qr)
let html = String(decoding: page.data, as: UTF8.self)
guard let uuid = Self.firstGroup(#"value="([0-9a-f]{32})" id="uuid""#, in: html)
?? Self.firstGroup(#"id="uuid"[^>]*value="([0-9a-f]{32})""#, in: html),
let enc = Self.firstGroup(#"value="([0-9a-f]{32})" id="enc""#, in: html)
?? Self.firstGroup(#"id="enc"[^>]*value="([0-9a-f]{32})""#, in: html)
else {
if Self.antispiderMarkers.contains(where: { html.contains($0)}) {
throw ChaoxingError.rateLimited
}
throw ChaoxingError.message("登录页结构变化，未找到二维码参数，请稍后重试")
}
qrUUID = uuid
qrEnc = enc

let image = try await perform(
makeRequest(Endpoint.passport + "/createqr", query: [
("uuid", uuid), ("fid", "-1")
]), jar: .qr)
// 限流/验证页会以 HTML 冒充图片回 200：按魔数验图，假图不交上层。
guard Self.isImageData(image.data) else {
throw ChaoxingError.rateLimited
}
// 与网页 JS 一致：种下「记住登录」标记，换长效会话。
mergeCookies([("retainlogin", "2")], into: .qr)
qrStartedAt = Date()
return image.data
}

/// 轮询一次扫码状态：true=登录成功（Cookie 已存 Keychain），
/// false=等待扫码/已扫待确认；过期/限流抛中文错误，上层应停轮询。
func pollQRLogin() async throws -> Bool {
await acquire()
defer { release()}
guard !qrUUID.isEmpty, let startedAt = qrStartedAt else {
throw ChaoxingError.message("二维码已过期，请重新获取")
}
if Date().timeIntervalSince(startedAt) > Self.qrTTL {
throw ChaoxingError.message("二维码已过期，请重新获取")
}
let result = try await perform(
makeRequest(Endpoint.passport + "/getauthstatus/v2", method: "POST", form: [
("enc", qrEnc), ("uuid", qrUUID),
("doubleFactorLogin", "0"), ("forbidotherlogin", "0")
], headers: ["X-Requested-With": "XMLHttpRequest"]), jar: .qr)
guard let object = try? JSONSerialization.jsonObject(with: result.data),
let dict = object as? [String: Any] else {
throw ChaoxingError.message("扫码状态返回异常，请重新获取二维码")
}
if Self.isTruthy(dict["status"]) {
guard !qrCookies.isEmpty else {
throw ChaoxingError.message("扫码成功但未拿到登录会话，请重新扫码")
}
boundCookies = qrCookies
persistBoundCookies()
qrUUID = ""
qrEnc = ""
qrStartedAt = nil
return true
}
let type = Self.stringValue(dict["type"])
if type == "2" {
throw ChaoxingError.message("二维码已过期，请重新获取")
}
return false // waiting / scanned（type=4）都继续等上层退避轮询
}

// MARK: - 只读同步（课程 + 作业 + 通知 + 签到活动）

/// 串行拉取全部未结课课程的作业、课程须知通知与进行中的签到活动。
/// 限流/会话失效/结构解析失败抛中文错误且不返回假数据，上层保留
/// 上次数据展示。
func fetchItems() async throws -> [ChaoxingItem] {
await acquire()
defer { release()}
try loadBoundCookies()
let (courses, _) = try await listCourses()
var items: [ChaoxingItem] = []
for course in courses where !course.ended {
let (stuURL, fields) = try await enterCourse(course)
items += try await listHomework(course: course, stuURL: stuURL, fields: fields)
items += try await fetchNotices(course: course, stuURL: stuURL)
items += try await fetchSignActivities(course: course)
}
return items.sorted {
switch ($0.deadline, $1.deadline) {
case let (a?, b?): return a < b
case (_?, nil): return true
case (nil, _?): return false
case (nil, nil): return $0.title < $1.title
}
}
}

// MARK: - 手动签到（仅用户本人当次明确调用，参数全部由用户提供）

/// 提交一次手动签到，成功返回「签到成功」，失败抛中文错误。
/// - code: 签到码，或二维码签到时用户扫到的二维码内容
/// - gesture: 用户亲手画的手势串
/// - captcha: 用户自己完成验证码后拿到的 validate 令牌（可空）
/// - latitude/longitude: 手机真实 GPS（WGS-84），只做坐标系换算
/// - photoData: 用户现拍照片（拍照签到）
/// 人脸类直接抛错提示去学习通；绝不重试提交（结果未知时如实告知）。
func manualSign(item: ChaoxingItem, code: String, gesture: String,
captcha: String, latitude: Double?, longitude: Double?,
photoData: Data?) async throws -> String {
await acquire()
defer { release()}
try loadBoundCookies()
guard !item.activeId.isEmpty else {
throw ChaoxingError.message("缺少签到活动信息，请刷新后再试或到学习通签到")
}

// 详情只读类型判定标记（口令字段绝不读取）：人脸类在此拦截。
var kind = Self.signKindKey(fromChinese: item.signKind)
if let detailKind = try await fetchSignDetailKind(activeId: item.activeId) {
kind = detailKind
}
if kind == "face" || item.signKind.contains("人脸") {
throw ChaoxingError.message("人脸签到请到学习通完成")
}
if kind.isEmpty { // 类型未知时按用户实际提供的内容判定，不猜口令
if photoData != nil { kind = "photo"}
else if !gesture.isEmpty { kind = "gesture"}
else if latitude != nil && longitude != nil { kind = "location"}
else if !code.isEmpty { kind = "code"}
else { kind = "plain"}
}

// classId/uid 不在 ChaoxingItem 里：课程列表只读解析补齐。
let (courses, pageUserId) = try await listCourses()
guard let course = courses.first(where: { $0.courseId == item.courseId}) else {
throw ChaoxingError.message("未找到该签到所属课程，请刷新后再试或到学习通签到")
}
let uid = cookieValue("_uid") ?? pageUserId

// 参数构造照安卓 build_sign_params：出现什么完全由用户输入决定。
var params: [(String, String)] = [
("activePrimaryId", item.activeId),
("courseId", course.courseId),
("classId", course.classId),
("uid", uid)
]
switch kind {
case "plain":
break
case "photo":
guard let photoData, !photoData.isEmpty else {
throw ChaoxingError.message("拍照签到需要先拍照")
}
params.append(("objectId", try await uploadSignPhoto(photoData)))
case "qr":
let enc = code.trimmingCharacters(in: .whitespacesAndNewlines)
guard !enc.isEmpty else {
throw ChaoxingError.message("二维码签到需要先扫码")
}
params.append(("enc", enc))
case "gesture", "code":
let signCode = (kind == "gesture" && !gesture.isEmpty ? gesture : code)
.trimmingCharacters(in: .whitespacesAndNewlines)
guard !signCode.isEmpty else {
throw ChaoxingError.message("请先输入签到口令")
}
params.append(("signCode", signCode))
case "location":
guard let latitude, let longitude else {
throw ChaoxingError.message("位置签到需要先获取定位")
}
let bd = Self.gpsToBD09(latitude: latitude, longitude: longitude)
params.append(("latitude", String(format: "%.6f", bd.latitude)))
params.append(("longitude", String(format: "%.6f", bd.longitude)))
params.append(("address", ""))
params.append(("ifTiJiao", "1"))
default:
throw ChaoxingError.message("未知签到类型，请到学习通完成")
}
let validate = captcha.trimmingCharacters(in: .whitespacesAndNewlines)
if !validate.isEmpty { params.append(("validate", validate))}

// 预签到（公开协议必做一步）；位置签到再走两步位置分析。
// 预步骤失败不吞掉：正式提交仍发（回执才是结论），失败文案带上。
var preOK = true
do {
_ = try await perform(makeRequest(Endpoint.signPre, query: [
("courseId", course.courseId), ("classId", course.classId),
("activePrimaryId", item.activeId), ("uid", uid)
], referer: Endpoint.activePage), jar: .bound)
} catch let error as ChaoxingError {
if case.sessionExpired = error { throw error}
if case.rateLimited = error { throw error}
preOK = false
}
if kind == "location" {
for url in [Endpoint.signAnalysis, Endpoint.signAnalysis2] {
do {
_ = try await perform(makeRequest(url, query: [
("activePrimaryId", item.activeId)
], referer: Endpoint.activePage), jar: .bound)
} catch let error as ChaoxingError {
if case.sessionExpired = error { throw error}
if case.rateLimited = error { throw error}
preOK = false
}
}
}

// 正式提交只发一次、绝不重试。口令在查询串是服务端协议所限，
// 本层不记录 params/URL。
let submitted: (data: Data, response: HTTPURLResponse)
do {
submitted = try await perform(
makeRequest(Endpoint.signSubmit, query: params,
referer: Endpoint.activePage),
jar: .bound, allowNon2xx: true)
} catch let error as ChaoxingError {
if case.sessionExpired = error { throw error}
if case.rateLimited = error { throw error}
throw ChaoxingError.message(
"签到请求已发出但网络中断，结果未知——请到学习通确认，不要重复签")
}
let text = String(decoding: submitted.data, as: UTF8.self)
let parsed = Self.parseSignResult(text: text,
statusCode: submitted.response.statusCode)
if parsed.ok { return parsed.message}
var message = parsed.message
if parsed.needCaptcha {
message = "这次签到需要完成验证码验证，请完成后再签或到学习通签到"
}
if !preOK { message += "（预签到步骤亦失败）"}
throw ChaoxingError.message(message)
}

// MARK: - 课程 / 进课 / 作业 / 通知 / 活动（照安卓 list_* / _fetch_*）

private struct CourseInfo {
var courseId: String
var classId: String
var cpi: String
var name: String
var ended: Bool
}

private func listCourses() async throws -> (courses: [CourseInfo], userId: String) {
let result = try await perform(makeRequest(Endpoint.courseList, query: [
("courseType", "1"), ("courseFolderId", "0"), ("courseFolderSize", "0")
]), jar: .bound)
let html = String(decoding: result.data, as: UTF8.self)
var courses: [CourseInfo] = []
for block in html.components(separatedBy: #"<li class="course clearfix""#).dropFirst() {
guard let head = Self.firstMatch(
#"courseId="(\d+)"\s+clazzId="(\d+)"\s+personId="(\d+)""#, in: block),
let name = Self.firstGroup(#"course-name[^>]*title="([^"]+)""#, in: block)
else { continue}
courses.append(CourseInfo(
courseId: head[1], classId: head[2], cpi: head[3],
name: Self.decodeEntities(name).trimmingCharacters(in: .whitespaces),
ended: block.contains("课程已结束")))
}
if courses.isEmpty {
if html.contains("登录") || (result.response.url?.absoluteString.contains("passport") ?? false) {
throw ChaoxingError.sessionExpired
}
throw ChaoxingError.message("课程列表解析为空，页面结构可能已变化（上次数据已保留）")
}
return (courses, Self.hiddenField(html, "userId") ?? "")
}

private func enterCourse(_ course: CourseInfo) async throws
-> (stuURL: String, fields: [String: String]) {
let result = try await perform(makeRequest(Endpoint.courseEnter, query: [
("courseid", course.courseId), ("clazzid", course.classId),
("vc", "1"), ("cpi", course.cpi), ("ismooc2", "1"), ("v", "2")
]), jar: .bound)
let html = String(decoding: result.data, as: UTF8.self)
var fields: [String: String] = [:]
for name in ["enc", "t", "workEnc", "oldenc", "openc"] {
fields[name] = Self.hiddenField(html, name) ?? ""
}
guard !(fields["enc"] ?? "").isEmpty, !(fields["workEnc"] ?? "").isEmpty else {
throw ChaoxingError.message(
"课程「\(course.name)」入口页缺少参数，页面结构可能已变化（上次数据已保留）")
}
return (result.response.url?.absoluteString ?? Endpoint.courseEnter, fields)
}

private func listHomework(course: CourseInfo, stuURL: String,
fields: [String: String]) async throws -> [ChaoxingItem] {
var (listURL, html) = try await workListPage(course: course, stuURL: stuURL,
fields: fields)
if html.contains("无权限") {
// enc 有时效：重新进课重试一次，仍无权限才如实抛错。
let reentered = try await enterCourse(course)
(listURL, html) = try await workListPage(course: course,
stuURL: reentered.stuURL,
fields: reentered.fields)
if html.contains("无权限") {
throw ChaoxingError.message(
"课程「\(course.name)」作业列表返回无权限（上次数据已保留）")
}
}

let statusMap = ["未交": "未交", "待批阅": "待批阅", "已完成": "已完成",
"待互评": "待批阅", "已互评": "已完成", "待重做": "未交"]
var byWorkId: [String: (item: ChaoxingItem, detailURL: String, isTaskRow: Bool)] = [:]
var order: [String] = []
for tag in Self.allGroups(#"<li[^>]*onclick="goTask\(this\);"[^>]*>"#, in: html) {
guard let dataURL = Self.firstGroup(#"data="([^"]+)""#, in: tag),
let label = Self.firstGroup(#"aria-label="([^"]*)""#, in: tag),
let workId = Self.firstGroup(#"workId=(\d+)"#, in: dataURL)
else { continue}
let parts = Self.decodeEntities(label)
.split(separator: ";", omittingEmptySubsequences: false)
.map { $0.trimmingCharacters(in: .whitespaces)}
let title = parts.first ?? ""
let rawStatus = parts.count > 1 ? parts[1] : ""
let status = statusMap[rawStatus] ?? "未知"
let isTaskRow = dataURL.contains("/work/task?")
if let old = byWorkId[workId], old.isTaskRow || !isTaskRow { continue}
if byWorkId[workId] == nil { order.append(workId)}
byWorkId[workId] = (
ChaoxingItem(id: "work-\(course.courseId)-\(workId)", kind: "作业",
courseName: course.name, title: title,
deadline: nil, status: status,
courseId: course.courseId),
Self.decodeEntities(dataURL), isTaskRow)
}

var items: [ChaoxingItem] = []
for workId in order {
guard var entry = byWorkId[workId] else { continue}
// 未交/待批阅/未知逐份进详情页取截止（串行节流）；已完成不拉。
if ["未交", "待批阅", "未知"].contains(entry.item.status) {
entry.item.deadline = try await fetchDeadline(
detailURL: entry.detailURL, referer: listURL)
}
items.append(entry.item)
}
return items
}

private func workListPage(course: CourseInfo, stuURL: String,
fields: [String: String]) async throws -> (url: String, html: String) {
let result = try await perform(makeRequest(Endpoint.workList, query: [
("courseId", course.courseId), ("classId", course.classId),
("cpi", course.cpi), ("ut", "s"), ("t", fields["t"] ?? ""),
("stuenc", fields["enc"] ?? ""), ("enc", fields["workEnc"] ?? "")
], referer: stuURL), jar: .bound)
return (result.response.url?.absoluteString ?? Endpoint.workList,
String(decoding: result.data, as: UTF8.self))
}

/// 作业详情页「作答时间:... 至...」结束时刻为截止；取不到返回 nil
/// （留空好过编造）。会话失效/限流照常上抛，普通网络失败只丢截止。
private func fetchDeadline(detailURL: String, referer: String) async throws -> Date? {
guard let url = URL(string: detailURL, relativeTo: URL(string: referer)) else {
return nil
}
let result: (data: Data, response: HTTPURLResponse)
do {
result = try await perform(
makeRequest(url.absoluteString, referer: referer), jar: .bound)
} catch let error as ChaoxingError {
if case.sessionExpired = error { throw error}
if case.rateLimited = error { throw error}
return nil
}
let text = Self.htmlText(String(decoding: result.data, as: UTF8.self))
return Self.parseDeadline(fromText: text)
}

private func fetchNotices(course: CourseInfo, stuURL: String) async throws -> [ChaoxingItem] {
let result = try await perform(makeRequest(Endpoint.notices, query: [
("courseId", course.courseId), ("clazzId", course.classId),
("cpi", course.cpi)
], referer: stuURL), jar: .bound)
var text = Self.htmlText(String(decoding: result.data, as: UTF8.self))
if text.isEmpty || text.contains("班级不存在") { return []}
if text.hasPrefix("课程须知") { text = String(text.dropFirst(4))}
if let range = text.range(of: "我已阅读") { text = String(text[..<range.lowerBound])}
let body = text.trimmingCharacters(in: .whitespaces)
guard !body.isEmpty else { return []}
return [ChaoxingItem(id: "notice-\(course.courseId)", kind: "通知",
courseName: course.name, title: "课程须知",
deadline: nil, status: String(body.prefix(200)),
courseId: course.courseId)]
}

/// 活动流只读发现进行中的签到（activeType 2/74）；只带判定字段，
/// 条目里若混有口令字段一律不透传。fid 取不到时跳过（传 0 会被
/// WAF 拦，安卓校准口径），不因此拖垮作业/通知同步。
private func fetchSignActivities(course: CourseInfo) async throws -> [ChaoxingItem] {
guard let fid = try await fid(course: course), fid != "0", !fid.isEmpty else {
return []
}
let result = try await perform(makeRequest(Endpoint.activeList, query: [
("fid", fid), ("courseId", course.courseId),
("classId", course.classId), ("showNotStartedActive", "0")
], referer: Endpoint.activePage), jar: .bound)
guard let object = try? JSONSerialization.jsonObject(with: result.data),
let dict = object as? [String: Any] else {
throw ChaoxingError.message("签到活动返回异常（上次数据已保留）")
}
guard Self.stringValue(dict["result"]) == "1" else {
let message = Self.stringValue(dict["errorMsg"])
if message.contains("登录") { throw ChaoxingError.sessionExpired}
return []
}
let rawList = (dict["data"] as? [String: Any])?["activeList"] as? [[String: Any]] ?? []
var items: [ChaoxingItem] = []
for entry in rawList {
let activeType = Int(Self.stringValue(entry["activeType"])) ?? 0
guard activeType == 2 || activeType == 74 else { continue}
let activeId = Self.stringValue(entry["id"])
guard !activeId.isEmpty else { continue}
let otherId = Int(Self.stringValue(entry["otherId"])) ?? -1
let signKind: String
switch otherId {
case 0: signKind = "普通"
case 2: signKind = "二维码"
case 3: signKind = "手势"
case 4: signKind = "位置"
case 5: signKind = "签到码"
default: signKind = "签到"
}
let endMs = Double(Self.stringValue(entry["endTime"])) ?? 0
let title = Self.stringValue(entry["nameOne"])
.trimmingCharacters(in: .whitespaces)
items.append(ChaoxingItem(
id: "sign-\(activeId)", kind: "签到", courseName: course.name,
title: title.isEmpty ? "签到" : title,
deadline: endMs > 0 ? Date(timeIntervalSince1970: endMs / 1000) : nil,
status: Self.stringValue(entry["userStatus"]) == "1" ? "已签" : "未签",
courseId: course.courseId, activeId: activeId, signKind: signKind))
}
return items
}

private func fid(course: CourseInfo) async throws -> String? {
if let fidCache { return fidCache}
if let fid = cookieValue("fid"), fid != "0", !fid.isEmpty {
fidCache = fid
return fid
}
do {
let result = try await perform(makeRequest(Endpoint.activePage, query: [
("courseid", course.courseId), ("clazzid", course.classId),
("cpi", course.cpi)
]), jar: .bound)
let html = String(decoding: result.data, as: UTF8.self)
if let fid = Self.firstGroup(#""fid"\s*:\s*(\d+)"#, in: html), fid != "0" {
fidCache = fid
return fid
}
} catch let error as ChaoxingError {
if case.sessionExpired = error { throw error}
if case.rateLimited = error { throw error}
}
return nil
}

/// 签到详情安全摘要：只读 otherId 与人脸/拍照判定标记，口令字段
/// （signCode/enc/教师坐标等）绝不读取。取不到返回 nil，由调用方
/// 按活动列表粗判类型继续；会话失效/限流照常上抛。
private func fetchSignDetailKind(activeId: String) async throws -> String? {
let result: (data: Data, response: HTTPURLResponse)
do {
result = try await perform(makeRequest(Endpoint.signDetail, query: [
("activePrimaryId", activeId), ("type", "1")
], referer: Endpoint.activePage), jar: .bound)
} catch let error as ChaoxingError {
if case.sessionExpired = error { throw error}
if case.rateLimited = error { throw error}
return nil
}
guard let object = try? JSONSerialization.jsonObject(with: result.data),
let dict = object as? [String: Any],
let inner = Self.signDetailInner(dict) else { return nil}
let faceFlags = ["openCheckFaceFlag", "ifFace", "checkFace", "faceFlag",
"checkFaceFlag", "needFace", "openFace", "isFace",
"faceCheck", "ifCheckFace", "openFaceCheck"]
if faceFlags.contains(where: { Self.isTruthy(inner[$0])}) { return "face"}
switch Int(Self.stringValue(inner["otherId"] ?? inner["otherid"])) ?? -1 {
case 0:
return (Self.isTruthy(inner["ifPhoto"]) || Self.isTruthy(inner["ifphoto"]))
? "photo" : "plain"
case 2: return "qr"
case 3: return "gesture"
case 4: return "location"
case 5: return "code"
default: return nil
}
}

/// 上传用户现拍照片取 objectId（拍照签到用，只传这一张）。
private func uploadSignPhoto(_ data: Data) async throws -> String {
let boundary = "ZhikeBoundary-\(UUID().uuidString)"
var body = Data()
body.append(Data("--\(boundary)\r\n".utf8))
body.append(Data("Content-Disposition: form-data; name=\"file\"; "
.utf8))
body.append(Data("filename=\"sign.jpg\"\r\n".utf8))
body.append(Data("Content-Type: image/jpeg\r\n\r\n".utf8))
body.append(data)
body.append(Data("\r\n--\(boundary)--\r\n".utf8))

var request = makeRequest(Endpoint.photoUpload, method: "POST",
referer: Endpoint.activePage)
request.setValue("multipart/form-data; boundary=\(boundary)",
forHTTPHeaderField: "Content-Type")
request.httpBody = body
let result = try await perform(request, jar: .bound)
guard let object = try? JSONSerialization.jsonObject(with: result.data) else {
throw ChaoxingError.message("照片上传返回异常，请到学习通签到")
}
if let dict = object as? [String: Any] {
if Self.stringValue(dict["result"]) == "0"
|| (dict["success"] as? Bool) == false {
throw ChaoxingError.message("照片上传被服务端拒绝，请到学习通签到")
}
var candidates: [[String: Any]] = [dict]
for key in ["data", "result", "file"] {
if let nested = dict[key] as? [String: Any] { candidates.append(nested)}
if let list = dict[key] as? [[String: Any]], let first = list.first {
candidates.append(first)
}
if let text = dict[key] as? String, !text.isEmpty,
text.count <= 256 {
return text
}
}
for candidate in candidates {
for key in ["objectId", "objectid", "object_id", "id"] {
let value = Self.stringValue(candidate[key])
if !value.isEmpty, value.count <= 256 { return value}
}
}
}
if let text = object as? String, !text.isEmpty, text.count <= 256 {
return text
}
throw ChaoxingError.message("照片上传未拿到回执，请到学习通签到")
}

// MARK: - 请求层（串行节流 / Cookie / 响应分类，照安卓 _check_resp）

private enum Jar { case qr, bound}

private func acquire() async {
if !operationBusy {
operationBusy = true
return
}
await withCheckedContinuation { continuation in
operationWaiters.append(continuation)
}
// 被 release 唤醒即接过所有权，operationBusy 保持 true。
}

private func release() {
if operationWaiters.isEmpty {
operationBusy = false
} else {
operationWaiters.removeFirst().resume()
}
}

private func throttle() async {
// 同会话出站最小间隔 0.5 秒（安卓扫码 0.4 / 同步基线 0.4–0.8）。
if let lastRequestAt {
let wait = 0.5 - Date().timeIntervalSince(lastRequestAt)
if wait > 0 {
try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
}
}
lastRequestAt = Date()
}

private func perform(_ request: URLRequest, jar: Jar,
allowNon2xx: Bool = false) async throws
-> (data: Data, response: HTTPURLResponse) {
await throttle()
var request = request
request.timeoutInterval = 15
request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
let cookies = jar == .qr ? qrCookies : (boundCookies ?? [])
if !cookies.isEmpty {
request.setValue(cookies.map { "\($0.0)=\($0.1)"}.joined(separator: "; "),
forHTTPHeaderField: "Cookie")
}
let data: Data
let response: URLResponse
do {
(data, response) = try await session.data(for: request)
} catch {
throw ChaoxingError.message("学习通连接失败，请检查网络后重试")
}
guard let http = response as? HTTPURLResponse else {
throw ChaoxingError.message("学习通返回异常，请稍后重试")
}
// Set-Cookie 轮换合并回对应会话；绑定会话同步回写 Keychain。
if let url = http.url {
let headerFields = http.allHeaderFields.reduce(into: [String: String]()) {
if let key = $1.key as? String, let value = $1.value as? String {
$0[key] = value
}
}
let received = HTTPCookie.cookies(withResponseHeaderFields: headerFields,
for: url)
if !received.isEmpty {
mergeCookies(received.map { ($0.name, $0.value)}, into: jar)
if jar == .bound { persistBoundCookies()}
}
}
try Self.checkResponse(data: data, response: http, jar: jar,
allowNon2xx: allowNon2xx)
return (data, http)
}

private static let antispiderMarkers = ["antispider", "anti-spider", "AntiSpider",
"请进行验证", "滑动验证", "安全验证"]

private static func checkResponse(data: Data, response: HTTPURLResponse,
jar: Jar, allowNon2xx: Bool) throws {
let urlText = response.url?.absoluteString ?? ""
// 扫码链路本身就在 passport2 域；绑定会话被重定向回登录页 = 失效。
if jar == .bound, urlText.contains("passport2.chaoxing.com") {
throw ChaoxingError.sessionExpired
}
let status = response.statusCode
let text = String(decoding: data, as: UTF8.self)
if status == 429 || status == 202
|| (jar == .qr && status == 403)
|| urlText.contains("antispider")
|| text.contains("")
|| (text.contains("9010") && text.contains("验证码"))
|| (status == 202 && antispiderMarkers.contains(where: { text.contains($0)})) {
throw ChaoxingError.rateLimited
}
if status >= 500 {
throw ChaoxingError.message("学习通服务暂时异常，请稍后重试")
}
if !allowNon2xx, !(200..<300).contains(status) {
throw ChaoxingError.message("学习通请求失败（HTTP \(status)），请稍后重试")
}
}

private func makeRequest(_ urlString: String,
query: [(String, String)] = [],
method: String = "GET",
form: [(String, String)]? = nil,
referer: String? = nil,
headers: [String: String] = [:]) -> URLRequest {
var full = urlString
if !query.isEmpty {
let separator = urlString.contains("?") ? "&" : "?"
full += separator + query
.map { "\(Self.percentEncode($0.0))=\(Self.percentEncode($0.1))"}
.joined(separator: "&")
}
var request = URLRequest(url: URL(string: full) ?? URL(fileURLWithPath: "/"))
request.httpMethod = method
if let form {
request.httpBody = Data(form
.map { "\(Self.percentEncode($0.0))=\(Self.percentEncode($0.1))"}
.joined(separator: "&").utf8)
request.setValue("application/x-www-form-urlencoded",
forHTTPHeaderField: "Content-Type")
}
if let referer {
request.setValue(referer, forHTTPHeaderField: "Referer")
}
for (key, value) in headers {
request.setValue(value, forHTTPHeaderField: key)
}
return request
}

private static func percentEncode(_ value: String) -> String {
var allowed = CharacterSet.alphanumerics
allowed.insert(charactersIn: "-._~")
return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
}

// MARK: - Cookie 存取（Keychain）

private func loadBoundCookies() throws {
if boundCookies != nil { return}
guard let stored = ChaoxingKeychain.load(service: Self.keychainService,
account: "cookie"),
!stored.isEmpty else {
throw ChaoxingError.notBound
}
boundCookies = stored.split(separator: ";").compactMap { part in
let pair = part.split(separator: "=", maxSplits: 1)
guard pair.count == 2 else { return nil}
return (pair[0].trimmingCharacters(in: .whitespaces),
pair[1].trimmingCharacters(in: .whitespaces))
}
if boundCookies?.isEmpty ?? true { throw ChaoxingError.notBound}
}

private func persistBoundCookies() {
guard let boundCookies, !boundCookies.isEmpty else { return}
ChaoxingKeychain.save(
value: boundCookies.map { "\($0.0)=\($0.1)"}.joined(separator: "; "),
service: Self.keychainService, account: "cookie")
}

private func mergeCookies(_ pairs: [(String, String)], into jar: Jar) {
func merge(_ target: inout [(String, String)]) {
for (name, value) in pairs {
if let index = target.firstIndex(where: { $0.0 == name}) {
target[index].1 = value
} else {
target.append((name, value))
}
}
}
switch jar {
case.qr: merge(&qrCookies)
case.bound:
var current = boundCookies ?? []
merge(&current)
boundCookies = current
}
}

private func cookieValue(_ name: String) -> String? {
boundCookies?.first(where: { $0.0 == name})?.1
}

// MARK: - 纯解析工具

private static func isImageData(_ data: Data) -> Bool {
let bytes = [UInt8](data.prefix(8))
if bytes.count >= 8, Array(bytes[0..<8]) == [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] {
return true
}
if bytes.count >= 3, Array(bytes[0..<3]) == [0xFF, 0xD8, 0xFF] { return true}
if bytes.count >= 6,
String(decoding: bytes[0..<6], as: UTF8.self).hasPrefix("GIF8") {
return true
}
return false
}

private static func isTruthy(_ value: Any?) -> Bool {
switch value {
case let bool as Bool: return bool
case let number as NSNumber: return number.intValue == 1
case let text as String:
return ["1", "true", "True", "TRUE", "Y", "y", "yes", "YES"].contains(text)
default: return false
}
}

private static func stringValue(_ value: Any?) -> String {
switch value {
case let text as String: return text
case let number as NSNumber:
return number.doubleValue == Double(number.int64Value)
? String(number.int64Value) : String(number.doubleValue)
case let bool as Bool: return bool ? "1" : "0"
default: return ""
}
}

private static func signKindKey(fromChinese text: String) -> String {
if text.contains("人脸") { return "face"}
if text.contains("拍照") { return "photo"}
if text.contains("二维码") { return "qr"}
if text.contains("手势") { return "gesture"}
if text.contains("位置") { return "location"}
if text.contains("签到码") || text.contains("验证码") { return "code"}
if text.contains("普通") { return "plain"}
return ""
}

/// 定位详情判定字段所在层（只找含 otherId 的那层，照安卓容错口径）。
private static func signDetailInner(_ payload: [String: Any]) -> [String: Any]? {
var candidates: [[String: Any]] = [payload]
for key in ["data", "signDetail", "detail", "result"] {
if let nested = payload[key] as? [String: Any] {
candidates.append(nested)
for innerKey in ["signDetail", "detail", "data"] {
if let deeper = nested[innerKey] as? [String: Any] {
candidates.append(deeper)
}
}
}
}
return candidates.first { $0["otherId"] != nil || $0["otherid"] != nil}
?? (candidates.count > 1 ? candidates[1] : payload)
}

/// 签到回执严格判定（照安卓 parse_sign_result）：成功只认明确形态，
/// {"success":false}、unsuccessful、非 2xx 一律失败，绝不假装成功。
private static func parseSignResult(text: String, statusCode: Int)
-> (ok: Bool, message: String, needCaptcha: Bool) {
let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
let lower = trimmed.lowercased()
if !(200..<300).contains(statusCode) {
let plain = String(htmlText(trimmed).prefix(120))
return (false, plain.isEmpty
? "签到未成功（学习通返回 HTTP \(statusCode)）" : plain, false)
}
if lower.contains("validate")
&& (lower.contains("captcha") || trimmed.contains("验证码")
|| lower.contains("need")) {
return (false, "这次签到需要完成验证码验证", true)
}
let failWords = ["失败", "错误", "未签", "不在", "已结束", "过期",
"fail", "error", "unsuccessful", "not success",
"invalid", "denied", "forbidden"]
let hasFail = failWords.contains { lower.contains($0) || trimmed.contains($0)}
if trimmed.hasPrefix("{") || trimmed.hasPrefix("["),
let data = trimmed.data(using: .utf8),
let object = try? JSONSerialization.jsonObject(with: data),
let dict = object as? [String: Any] {
for key in ["success", "result", "status", "ok"] where dict[key] != nil {
let value = dict[key]
if isTruthy(value) || stringValue(value) == "success"
|| stringValue(value) == "SUCCESS" {
return (true, "签到成功", false)
}
let message = [dict["msg"], dict["message"], dict["errorMsg"]]
.map { stringValue($0)}.first { !$0.isEmpty} ?? ""
return (false, message.isEmpty
? "签到未成功（学习通未返回原因）"
: String(message.prefix(120)), false)
}
}
if !hasFail {
let bare = trimmed.trimmingCharacters(
in: CharacterSet(charactersIn: " \t\n.!。;；:：")).lowercased()
if bare == "success" || trimmed.contains("签到成功")
|| trimmed.contains("签退成功") {
return (true, "签到成功", false)
}
if trimmed.contains("已签到") && !trimmed.contains("未签到") {
return (true, "签到成功", false)
}
}
let plain = String(htmlText(trimmed).prefix(120))
return (false, plain.isEmpty ? "签到未成功（学习通未返回原因）" : plain, false)
}

/// 作答时间范围结束时刻为截止；无年份时取离今天最近的年份，
/// 23:59 按 23:59:59 计（照安卓 _infer_year / _deadline_adjust）。
private static func parseDeadline(fromText text: String) -> Date? {
var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
func makeDate(year: Int, month: Int, day: Int, hour: Int, minute: Int) -> Date? {
var components = DateComponents()
components.year = year
components.month = month
components.day = day
components.hour = hour
components.minute = minute
components.second = (hour == 23 && minute == 59) ? 59 : 0
guard let date = calendar.date(from: components) else { return nil}
// 非法日期（如 2 月 30 日）会被 Calendar 顺延，须回读校验。
let back = calendar.dateComponents([.year,.month,.day], from: date)
guard back.year == year, back.month == month, back.day == day else {
return nil
}
return date
}
if let groups = firstMatch(
#"作答时间[:：]?\s*(\d{4})-(\d{1,2})-(\d{1,2})\s+(\d{1,2}):(\d{2})\s*至\s*(\d{4})-(\d{1,2})-(\d{1,2})\s+(\d{1,2}):(\d{2})"#,
in: text), groups.count > 10,
let year = Int(groups[6]), let month = Int(groups[7]),
let day = Int(groups[8]), let hour = Int(groups[9]),
let minute = Int(groups[10]) {
return makeDate(year: year, month: month, day: day, hour: hour, minute: minute)
}
if let groups = firstMatch(
#"作答时间[:：]?\s*(\d{1,2})-(\d{1,2})\s+(\d{1,2}):(\d{2})\s*至\s*(\d{1,2})-(\d{1,2})\s+(\d{1,2}):(\d{2})"#,
in: text), groups.count > 8,
let month = Int(groups[5]), let day = Int(groups[6]),
let hour = Int(groups[7]), let minute = Int(groups[8]) {
let now = Date()
let currentYear = calendar.component(.year, from: now)
return ((currentYear - 2)...(currentYear + 2))
.compactMap { makeDate(year: $0, month: month, day: day,
hour: hour, minute: minute)}
.min { abs($0.timeIntervalSince(now)) < abs($1.timeIntervalSince(now))}
}
return nil
}

// MARK: 坐标换算（WGS-84 真实 GPS → BD-09 提交口径，只换坐标系不偏移位置）

private static func gpsToBD09(latitude: Double, longitude: Double)
-> (latitude: Double, longitude: Double) {
let gcj = wgs84ToGCJ02(latitude: latitude, longitude: longitude)
let xPi = Double.pi * 3000.0 / 180.0
let z = sqrt(gcj.longitude * gcj.longitude + gcj.latitude * gcj.latitude)
+ 0.00002 * sin(gcj.latitude * xPi)
let theta = atan2(gcj.latitude, gcj.longitude)
+ 0.000003 * cos(gcj.longitude * xPi)
return (z * sin(theta) + 0.006, z * cos(theta) + 0.0065)
}

private static func wgs84ToGCJ02(latitude: Double, longitude: Double)
-> (latitude: Double, longitude: Double) {
func transformLatitude(x: Double, y: Double) -> Double {
var result = -100.0 + 2.0 * x + 3.0 * y + 0.2 * y * y
+ 0.1 * x * y + 0.2 * sqrt(abs(x))
result += (20.0 * sin(6.0 * x * .pi) + 20.0 * sin(2.0 * x * .pi)) * 2.0 / 3.0
result += (20.0 * sin(y * .pi) + 40.0 * sin(y / 3.0 * .pi)) * 2.0 / 3.0
result += (160.0 * sin(y / 12.0 * .pi)
+ 320.0 * sin(y * .pi / 30.0)) * 2.0 / 3.0
return result
}
func transformLongitude(x: Double, y: Double) -> Double {
var result = 300.0 + x + 2.0 * y + 0.1 * x * x
+ 0.1 * x * y + 0.1 * sqrt(abs(x))
result += (20.0 * sin(6.0 * x * .pi) + 20.0 * sin(2.0 * x * .pi)) * 2.0 / 3.0
result += (20.0 * sin(x * .pi) + 40.0 * sin(x / 3.0 * .pi)) * 2.0 / 3.0
result += (150.0 * sin(x / 12.0 * .pi)
+ 300.0 * sin(x / 30.0 * .pi)) * 2.0 / 3.0
return result
}
guard (72.004...137.8347).contains(longitude),
(0.8293...55.8271).contains(latitude) else {
return (latitude, longitude)
}
let a = 6378245.0
let ee = 0.00669342162296594323
var dLat = transformLatitude(x: longitude - 105.0, y: latitude - 35.0)
var dLng = transformLongitude(x: longitude - 105.0, y: latitude - 35.0)
let radLat = latitude / 180.0 * .pi
var magic = sin(radLat)
magic = 1 - ee * magic * magic
let sqrtMagic = sqrt(magic)
dLat = dLat * 180.0 / ((a * (1 - ee)) / (magic * sqrtMagic) * .pi)
dLng = dLng * 180.0 / (a / sqrtMagic * cos(radLat) * .pi)
return (latitude + dLat, longitude + dLng)
}

// MARK: HTML / 正则工具

private static func htmlText(_ html: String) -> String {
var text = html
for pattern in [#"<script[\s\S]*?</script>"#, #"<style[\s\S]*?</style>"#,
#"<[^>]+>"#] {
text = text.replacingOccurrences(of: pattern, with: " ",
options: .regularExpression)
}
text = decodeEntities(text)
return text.replacingOccurrences(of: #"\s+"#, with: " ",
options: .regularExpression)
.trimmingCharacters(in: .whitespaces)
}

private static func decodeEntities(_ text: String) -> String {
text.replacingOccurrences(of: "&amp;", with: "&")
.replacingOccurrences(of: "&lt;", with: "<")
.replacingOccurrences(of: "&gt;", with: ">")
.replacingOccurrences(of: "&quot;", with: "\"")
.replacingOccurrences(of: "&#39;", with: "'")
.replacingOccurrences(of: "&nbsp;", with: " ")
}

private static func hiddenField(_ html: String, _ field: String) -> String? {
let escaped = NSRegularExpression.escapedPattern(for: field)
return firstGroup("id=\"\(escaped)\"[^>]*value=\"([^\"]*)\"", in: html)
?? firstGroup("value=\"([^\"]*)\"[^>]*id=\"\(escaped)\"", in: html)
}

private static func firstGroup(_ pattern: String, in text: String) -> String? {
guard let groups = firstMatch(pattern, in: text), groups.count > 1 else {
return nil
}
return groups[1]
}

private static func firstMatch(_ pattern: String, in text: String) -> [String]? {
guard let regex = try? NSRegularExpression(pattern: pattern),
let match = regex.firstMatch(
in: text, range: NSRange(text.startIndex..., in: text)) else {
return nil
}
return (0..<match.numberOfRanges).map { index in
guard let range = Range(match.range(at: index), in: text) else { return ""}
return String(text[range])
}
}

private static func allGroups(_ pattern: String, in text: String) -> [String] {
guard let regex = try? NSRegularExpression(pattern: pattern) else { return []}
return regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
.compactMap { match in
Range(match.range, in: text).map { String(text[$0])}
}
}
}

// MARK: - Keychain 小封装（本文件私有；现有 KeychainStore 无通用键值 API）

private enum ChaoxingKeychain {
@discardableResult
static func save(value: String, service: String, account: String) -> Bool {
delete(service: service, account: account)
let query: [String: Any] = [
kSecClass as String: kSecClassGenericPassword,
kSecAttrService as String: service,
kSecAttrAccount as String: account,
kSecValueData as String: Data(value.utf8),
kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
]
return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
}

static func load(service: String, account: String) -> String? {
let query: [String: Any] = [
kSecClass as String: kSecClassGenericPassword,
kSecAttrService as String: service,
kSecAttrAccount as String: account,
kSecReturnData as String: true,
kSecMatchLimit as String: kSecMatchLimitOne
]
var item: CFTypeRef?
guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
let data = item as? Data else { return nil}
return String(data: data, encoding: .utf8)
}

static func delete(service: String, account: String) {
let query: [String: Any] = [
kSecClass as String: kSecClassGenericPassword,
kSecAttrService as String: service,
kSecAttrAccount as String: account
]
SecItemDelete(query as CFDictionary)
}
}
