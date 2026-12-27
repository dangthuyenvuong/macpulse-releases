import Foundation
import MacPulseCore
import Testing

@Suite("Docker Compose")
struct DockerComposeTests {
    @Test func readsBothShapesOfPs() {
        let line = #"{"Service":"db","State":"running","Status":"Up 2 hours","Publishers":[{"PublishedPort":5434},{"PublishedPort":5434},{"PublishedPort":0}]}"#
        let stopped = #"{"Service":"db","State":"exited","Status":"Exited (0)"}"#
        let expected = [ComposeService(name: "db", state: "running", status: "Up 2 hours", ports: [5434])]
        #expect(DockerCompose.parse(line + "\n" + stopped) == expected)
        #expect(DockerCompose.parse("[\(stopped),\(line)]") == expected)
        #expect(DockerCompose.parse("nonsense").isEmpty)
    }

    @Test func listsServicesWithoutContainers() {
        let merged = DockerCompose.merge(names: ["redis", "db"], containers: [.init(name: "db", state: "running")])
        #expect(merged.map(\.name) == ["db", "redis"])
        #expect(merged.map(\.isRunning) == [true, false])
    }

    @Test func onlyPlainNamesReachTheShell() {
        #expect(DockerCompose.isValidName("api_v2.web-1"))
        for name in ["", "-v", "a b", "a;rm", "$(x)", "é"] {
            #expect(!DockerCompose.isValidName(name))
        }
        let command = DockerCompose.logs("db", of: "/nowhere/it's.yml", docker: "/a b/docker")
        #expect(command.script == #"'/a b/docker' compose -f 'it'\''s.yml' logs --follow --tail 200 db"#)
        #expect(command.directory == "/nowhere")
    }

    @Test func namesOnlyTheFilesComposeWouldNotPick() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for name in ["compose.yaml", "docker-compose.yml"] {
            try Data().write(to: root.appendingPathComponent(name))
        }
        let picked = DockerCompose.logs("db", of: root.path + "/compose.yaml", docker: "docker")
        #expect(picked.script == "'docker' compose logs --follow --tail 200 db")
        let other = DockerCompose.logs("db", of: root.path + "/docker-compose.yml", docker: "docker")
        #expect(other.script == "'docker' compose -f 'docker-compose.yml' logs --follow --tail 200 db")
    }

    @Test func tellsConditionsApart() {
        func condition(_ state: String?, _ status: String = "") -> ComposeService.Condition {
            ComposeService(name: "a", state: state, status: status).condition
        }
        #expect(condition(nil) == .notCreated)
        #expect(condition("running", "Up 2 hours (healthy)") == .running)
        #expect(condition("running", "Up 2 hours (unhealthy)") == .failed)
        #expect(condition("running", "Up 1 second (health: starting)") == .starting)
        #expect(condition("exited", "Exited (143) 1 minute ago") == .stopped)
        #expect(condition("exited", "Exited (1) 1 minute ago") == .failed)
    }

    @Test func remembersPickedFiles() {
        var list = DevProjectList()
        list.add(URL(fileURLWithPath: "/tmp/demo"))
        let id = list.projects[0].id
        list.addComposeFiles(["/tmp/demo/a.yml"], to: id)
        list.addComposeFiles(["/tmp/demo/a.yml", "/tmp/demo/b.yml"], to: id)
        #expect(list.projects[0].composeFiles == ["/tmp/demo/a.yml", "/tmp/demo/b.yml"])
        list.removeComposeFile("/tmp/demo/a.yml", from: id)
        list.removeComposeFile("/tmp/demo/b.yml", from: id)
        #expect(list.projects[0].composeFiles == nil)
    }
}
