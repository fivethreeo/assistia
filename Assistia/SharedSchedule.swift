import Foundation

struct SwapPick: Hashable, Encodable {
    let day: Int
    let id: UUID
}

struct ScheduleEdit: Encodable {
    let kind: String
    var id: UUID?
    var day: Int?
    var shifts: [Shift]?
    var draft: Rotation?
    var all: Bool?
    var keep: Bool?
    var approve: Bool?
    var official: Bool?
    var original: String?
    var name: String?
    var code: String?
    var night: Bool?
    var delete: Bool?
    var color: Int?
    var start: Int?
    var end: Int?
    var recipient: String?
    var picks: [SwapPick]?

    var isSwap: Bool { kind == "swap" || kind == "answerSwap" || kind == "reassign" }
}

struct SharedSchedule: Decodable {
    let plan: Schedule
    let revision: Int
    let admin: Bool
    let employee: String?
    var token: String?

    private struct Input: Encodable {
        let action: String
        var token: String?
        var revision: Int?
        var login: String?
        var password: String?
        var newPassword: String?
        var change: ScheduleEdit?
        var request: ChangeRequest?
        var employee: String?
        var invite: String?
        var week: Int?
        var official: Bool?
    }

    struct Failure: Decodable, LocalizedError {
        let error: String
        var expired = false
        enum CodingKeys: String, CodingKey { case error }
        var errorDescription: String? { error }
    }

    private static func send(_ body: Input) async throws -> Data {
        var request = URLRequest(url: URL(string: "https://webeasy.cavabonga.no/assistia/")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 20
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(body)
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode
        guard status == 200 else {
            var failure = (try? JSONDecoder().decode(Failure.self, from: data))
                ?? Failure(error: "Kunne ikke kontakte turnustjenesten.")
            failure.expired = status == 401 && body.token != nil
            throw failure
        }
        return data
    }

    static func login(_ name: String, password: String, invite: String? = nil) async throws -> Self {
        let data = try await send(Input(action: invite == nil ? "login" : "register",
                                        login: name, password: password, invite: invite))
        let session = try JSONDecoder().decode(Self.self, from: data)
        guard session.token != nil else { throw URLError(.badServerResponse) }
        return session
    }

    func changePassword(current: String, new: String) async throws {
        _ = try await Self.send(Input(action: "password", token: token, password: current, newPassword: new))
    }

    func invitation(for employee: String, revoke: Bool) async throws -> URL? {
        struct Invitation: Decodable { let link: URL }
        let data = try await Self.send(Input(action: revoke ? "revoke" : "invite", token: token, employee: employee))
        if revoke { return nil }
        return try JSONDecoder().decode(Invitation.self, from: data).link
    }

    func sync(change: ScheduleEdit? = nil, proposal: ChangeRequest? = nil, revising: Bool = false) async throws -> Self {
        let action: String
        if change?.isSwap == true { action = "swap" }
        else if revising { action = "revise" }
        else if let proposal { action = proposal.direct == true ? "internal" : "propose" }
        else { action = change == nil ? "load" : "change" }
        let data = try await Self.send(Input(action: action, token: token, revision: revision,
                                             change: change, request: proposal))
        var result = try JSONDecoder().decode(Self.self, from: data)
        result.token = token
        return result
    }

    func pdf(week: Int, official: Bool) async throws -> Data {
        let data = try await Self.send(Input(action: "pdf", token: token, revision: revision,
                                             week: week, official: official))
        guard data.starts(with: "%PDF-".utf8) else { throw Failure(error: "Kunne ikke lage PDF.") }
        return data
    }

    func changes() async throws -> Self? {
        struct Poll: Decodable { let unchanged: Bool? }
        let data = try await Self.send(Input(action: "changes", token: token, revision: revision))
        let decoder = JSONDecoder()
        if try decoder.decode(Poll.self, from: data).unchanged == true { return nil }
        var updated = try decoder.decode(Self.self, from: data)
        updated.token = token
        return updated
    }

    func logout() async {
        _ = try? await Self.send(Input(action: "logout", token: token))
    }
}
