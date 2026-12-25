import Foundation
import Testing
@testable import AshCore

@Suite("Local domains")
struct LocalDomainsTests {
    private func route(_ host: String, _ dial: String, match: String = "") -> String {
        """
        {"match":[{"host":["\(host)"]}],"handle":[{"handler":"subroute","routes":[
          {\(match)"handle":[{"handler":"reverse_proxy","upstreams":[{"dial":"\(dial)"}]}]}]}]}
        """
    }

    private func parse(_ routes: [String], listen: String = ":443") -> [Int: String] {
        let json = #"{"srv0":{"listen":["\#(listen)"],"routes":[\#(routes.joined(separator: ","))]}}"#
        return LocalDomains.parse(Data(json.utf8)).mapValues(\.absoluteString)
    }

    @Test func findsTheDomainOfAPort() {
        #expect(parse([route("shop.local", "localhost:8100"), route("api.local", "127.0.0.1:8101"), route("db.local", "[::1]:8102")])
            == [8100: "https://shop.local", 8101: "https://api.local", 8102: "https://db.local"])
        #expect(parse([route("shop.local", "localhost:8100")], listen: ":80") == [8100: "http://shop.local"])
    }

    @Test func theFirstDomainWins() {
        #expect(parse([route("a.local", "localhost:1"), route("b.local", "localhost:1")]) == [1: "https://a.local"])
    }

    @Test func httpsWinsOverHTTP() {
        let json = """
        {"a":{"listen":[":80"],"routes":[\(route("plain.local", "localhost:1"))]},
         "b":{"listen":[":443"],"routes":[\(route("secure.local", "localhost:1"))]}}
        """
        #expect(LocalDomains.parse(Data(json.utf8))[1]?.absoluteString == "https://secure.local")
    }

    @Test func skipsWhatDoesNotOpenTheService() {
        #expect(parse([
            route("other.local", "192.168.1.5:8100"),
            route("socket.local", "unix//tmp/app.sock"),
            route("*.shop.local", "localhost:8101"),
            route("shop.local", "localhost:8102", match: #""match":[{"path":["/api/*"]}],"#),
        ]).isEmpty)
        #expect(parse([route("shop.local", "localhost:8100")], listen: ":9000").isEmpty)
    }

    @Test(arguments: ["", "null", "[]", #"{"srv0":{}}"#])
    func damagedAnswersGiveNothing(_ json: String) {
        #expect(LocalDomains.parse(Data(json.utf8)).isEmpty)
    }
}
