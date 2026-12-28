import Foundation

/// The MP Bhulekh public web portal (webgis2.mpbhulekh.gov.in), as measured live on 20 Dec 2026:
/// JSON POSTs with no cookies, no login and nothing encrypted.
enum BhulekhPortal {
    static let base = URL(string: "https://webgis2.mpbhulekh.gov.in")!
    static let host = "webgis2.mpbhulekh.gov.in"

    /// Two constants copied from the portal's own web bundle on 20 Dec 2026: the request id
    /// (`customAPIHeaders` there, the same for every visitor) and the app version. A portal release
    /// may change either; when every call starts failing with a 4xx, look here first.
    static let requestID = "dNC91D4P-EWIB-WEUIWB-34NJDJBS"
    static let appVersion = "1.1.171-5"

    /// The portal's tenant extension; its web app adds it to the body of every POST.
    static let tenant = "gov.in"
    /// The portal sends 1 for its public pages.
    static let moduleID = 1

    static let captchaPath = "/captcha/v1/public/generate"
    static let surveysPath = "/landrecords/revenue/master/v1/surveys/blocks/public"
    static let ownersPath = "/landrecords/revenue/master/v1/land/parcel/owner/details/public"
    static let parcelPath = "/landrecords/revenue/master/v1/land/parcel/meta/details/public"

    static let ownerProperties = ["owner_info", "owner_description", "ownership_type_description", "caste_category_description",
                                  "gender_description", "caste_description", "relation_description", "authorized_person_details"]
}

/// Asks the portal who owns a survey number the way its own page does: a captcha, the survey's
/// parcel id (no captcha), the owners (the captcha is sent in the body, and the reply carries a
/// token), then the parcel's facts with that token. The portal's separate captcha "validate"
/// endpoint is never called: it consumes the captcha, so the owners call after it fails.
public struct BhulekhRecordClient: LandRecordChecking {
    public static let timeout: TimeInterval = 40
    /// The owners reply of a plot with many owners is a few tens of KB; past this it is not the API.
    public static let responseLimit = 2_000_000
    private let transport: any RCMSTransport

    /// Without a transport, a new ephemeral session with no cookie store at all.
    public init(transport: (any RCMSTransport)? = nil) {
        self.transport = transport ?? URLSessionBhulekhTransport()
    }

    public func challenge() async throws -> CaptchaChallenge {
        let reply = try await post(BhulekhPortal.captchaPath, ["complexity": "EASY", "customer": "MP", "length": 5])
        guard let data = reply.json["data"] as? [String: Any], let uri = data["captcha"] as? String,
              let comma = uri.firstIndex(of: ","), uri.hasPrefix("data:image/"),
              let image = Data(base64Encoded: String(uri[uri.index(after: comma)...])), !image.isEmpty else {
            throw LandRecordError.pageChanged("captcha image")
        }
        guard let timestamp = Self.integer(data["timestamp"]) else { throw LandRecordError.pageChanged("captcha timestamp") }
        return CaptchaChallenge(image: image, timestamp: timestamp)
    }

    public func check(_ query: LandRecordQuery, survey: LandSurvey, challenge: CaptchaChallenge, answer: String) async throws -> LandSurveyOutcome {
        guard query.villageID > 0, LandRecordQuery.isValidSurveyNo(survey.surveyNo) else { throw LandRecordError.invalidQuery }
        let code = answer.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard !code.isEmpty, code.count <= 12 else { throw LandRecordError.wrongCaptcha }

        let parcelID: String
        if let known = survey.parcelID { parcelID = known } else { parcelID = try await lookUpParcel(village: query.villageID, surveyNo: survey.surveyNo) }

        let owners = try await post(BhulekhPortal.ownersPath, [
            "loc_id": query.villageID, "parcel_id": parcelID, "captcha": code, "captcha_timestamp": challenge.timestamp,
            "module_id": BhulekhPortal.moduleID, "required_information": BhulekhPortal.ownerProperties,
        ], captchaToken: "")
        let (rows, reported) = try Self.owners(in: owners.json)

        // The owners are the answer; the parcel facts are a second call that may fail without
        // taking them away.
        var facts: LandParcelFacts?
        do {
            let parcel = try await post(BhulekhPortal.parcelPath, [
                "loc_id": query.villageID, "parcel_id": parcelID, "module_id": BhulekhPortal.moduleID,
                "required_information": ["parcel_info"],
            ], captchaToken: owners.captchaToken ?? "")
            facts = try Self.facts(in: parcel.json)
        } catch is LandRecordError {
            facts = nil
        }
        return LandSurveyOutcome(surveyNo: survey.surveyNo, rows: rows, reportedCount: reported, lookFor: query.lookFor, facts: facts)
    }

    // MARK: Calls

    private func lookUpParcel(village: Int, surveyNo: String) async throws -> String {
        let reply = try await post(BhulekhPortal.surveysPath, [
            "loc_id": village, "limit": 100, "page": 1, "search_query": surveyNo, "module_id": BhulekhPortal.moduleID,
        ])
        guard let rows = reply.json["data"] as? [[String: Any]] else { throw LandRecordError.pageChanged("survey list") }
        // The search is a prefix match: "412" lists 412/1 and 412/3 too, so only the exact number counts.
        guard let row = rows.first(where: { Self.text($0["parcel_no"]) == surveyNo }) else { throw LandRecordError.surveyNotFound(surveyNo) }
        guard let id = Self.text(row["parcel_id"]), LandRecordQuery.isValidParcelID(id) else { throw LandRecordError.pageChanged("parcel id") }
        return id
    }

    static func request(path: String, body: [String: Any], captchaToken: String?) throws -> URLRequest {
        var body = body
        body["tenant_id"] = BhulekhPortal.tenant
        var request = URLRequest(url: BhulekhPortal.base.appending(path: path), cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys, .withoutEscapingSlashes])
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/plain, */*", forHTTPHeaderField: "Accept")
        request.setValue(BhulekhPortal.base.absoluteString, forHTTPHeaderField: "Origin")
        request.setValue(BhulekhPortal.base.absoluteString + "/", forHTTPHeaderField: "Referer")
        request.setValue(BhulekhPortal.requestID, forHTTPHeaderField: "qp-tc-request-id")
        request.setValue(BhulekhPortal.appVersion, forHTTPHeaderField: "app_v")
        if let captchaToken { request.setValue(captchaToken, forHTTPHeaderField: "x-captcha-token") }
        return request
    }

    private struct Reply {
        var json: [String: Any]
        var captchaToken: String?
    }

    /// Every transport failure reads as offline except a cancellation, which the caller asked for
    /// and must not be told about as an error.
    private func post(_ path: String, _ body: [String: Any], captchaToken: String? = nil) async throws -> Reply {
        try Task.checkCancellation()
        let request: URLRequest
        do { request = try Self.request(path: path, body: body, captchaToken: captchaToken) } catch { throw LandRecordError.invalidQuery }
        let data: Data
        let response: HTTPURLResponse
        do {
            (data, response) = try await transport.send(request)
        } catch let error as LandRecordError {
            throw error
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw LandRecordError.offline
        }
        guard data.count <= Self.responseLimit else { throw LandRecordError.pageChanged("response size") }
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard (200...299).contains(response.statusCode) else {
            // A wrong or already-used captcha answers 400 with a CAPTCHA_ code (CAPTCHA_10001 measured).
            if response.statusCode == 400, let code = json?["code"] as? String, code.hasPrefix("CAPTCHA_") { throw LandRecordError.wrongCaptcha }
            throw LandRecordError.httpStatus(response.statusCode)
        }
        guard let json else { throw LandRecordError.pageChanged("json") }
        let token = response.value(forHTTPHeaderField: "x-captcha-token").flatMap { $0.isEmpty ? nil : $0 }
        return Reply(json: json, captchaToken: token)
    }

    // MARK: Reading the replies

    /// A string or a number as text, trimmed; nil when absent, null or empty.
    static func text(_ value: Any?) -> String? {
        let text: String?
        switch value {
        case let string as String: text = string
        // A decimal goes through Swift's shortest exact form: NSNumber.stringValue printed an area the
        // portal sent as 0.085 as "0.08500000000000001" (measured 29 Dec 2026). Whole numbers keep stringValue.
        case let number as NSNumber where CFGetTypeID(number) != CFBooleanGetTypeID():
            text = CFNumberIsFloatType(number) ? "\(number.doubleValue)" : number.stringValue
        default: text = nil
        }
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    static func integer(_ value: Any?) -> Int64? {
        switch value {
        case let number as NSNumber where CFGetTypeID(number) != CFBooleanGetTypeID(): number.int64Value
        case let string as String: Int64(string.trimmingCharacters(in: .whitespaces))
        default: nil
        }
    }

    /// The owners and the portal's own count. A reply where no row has any name is the portal
    /// changing its field names, not an empty record: reading it as "nobody listed" would tell the
    /// person their name is missing.
    static func owners(in json: [String: Any]) throws -> ([LandOwnerRow], Int?) {
        let list: [[String: Any]]
        switch json["data"] {
        case let rows as [[String: Any]]: list = rows
        case let row as [String: Any]: list = [row]
        default: throw LandRecordError.pageChanged("owner rows")
        }
        var rows: [LandOwnerRow] = []
        for item in list {
            guard let description = item["owner_description"] as? [String: Any] else { throw LandRecordError.pageChanged("owner_description") }
            func joined(_ keys: [String]) -> String { keys.compactMap { text(description[$0]) }.joined(separator: " ") }
            let relation = text(description["guardian_name"]) ?? text(description["guardian_name_ll"])
                ?? joined(["rel_fname_ll", "rel_mname_ll", "rel_lname_ll"])
            let share = (item["owner_info"] as? [String: Any]).flatMap { text($0["owner_share_char"]) }
            rows.append(LandOwnerRow(localName: joined(["fname_ll", "mname_ll", "lname_ll"]),
                                     englishName: joined(["fname_en", "mname_en", "lname_en"]), relation: relation, share: share))
        }
        if !rows.isEmpty, rows.allSatisfy({ $0.localName.isEmpty && $0.englishName.isEmpty }) { throw LandRecordError.pageChanged("owner names") }
        return (rows, integer(json["count"]).map { Int(clamping: $0) })
    }

    static func facts(in json: [String: Any]) throws -> LandParcelFacts {
        guard let rows = json["data"] as? [[String: Any]], let info = rows.first?["parcel_info"] as? [String: Any] else {
            throw LandRecordError.pageChanged("parcel_info")
        }
        let extent = text(info["extent"]).map { TaskLiveCheckResult.clipped($0) }
        let use = (text(info["land_use_type_description_en"]) ?? text(info["land_use_type_description_ll"])).map { TaskLiveCheckResult.clipped($0) }
        return LandParcelFacts(extent: extent, landUse: use)
    }
}

/// An ephemeral URLSession with no cookie handling: the portal sets none that its API needs, and a
/// cookie from an earlier lookup must never ride along with a later one.
public final class URLSessionBhulekhTransport: RCMSTransport {
    private let session: URLSession
    public var configuration: URLSessionConfiguration { session.configuration }
    var sessionDelegate: (any URLSessionDelegate)? { session.delegate }

    public init() {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = BhulekhRecordClient.timeout
        configuration.timeoutIntervalForResource = BhulekhRecordClient.timeout * 3
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.waitsForConnectivity = false
        session = URLSession(configuration: configuration, delegate: BhulekhRedirectGuard(), delegateQueue: nil)
    }

    deinit { session.finishTasksAndInvalidate() }

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw LandRecordError.pageChanged("HTTP response") }
        return (data, http)
    }
}

/// A 307 or 308 would repost the body, captcha answer included, wherever the answer pointed, so only
/// the portal's own host is followed.
public final class BhulekhRedirectGuard: NSObject, URLSessionTaskDelegate, Sendable {
    static func allows(_ url: URL?) -> Bool {
        guard let url, url.scheme?.lowercased() == "https", let host = url.host()?.lowercased() else { return false }
        return host == BhulekhPortal.host
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                           newRequest request: URLRequest) async -> URLRequest? {
        Self.allows(request.url) ? request : nil
    }
}
