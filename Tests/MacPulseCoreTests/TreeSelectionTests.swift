import Testing
@testable import MacPulseCore

struct TreeSelectionTests {
    @Test func rangeRunsEitherWay() {
        let rows = ["/a", "/b", "/c", "/d"]
        #expect(TreeSelection.range(in: rows, anchor: "/b", head: "/d") == ["/b", "/c", "/d"])
        #expect(TreeSelection.range(in: rows, anchor: "/c", head: "/a") == ["/a", "/b", "/c"])
        #expect(TreeSelection.range(in: rows, anchor: "/gone", head: "/b") == ["/b"])
    }

    @Test func aFolderStandsForWhatIsInIt() {
        #expect(TreeSelection.topmost(["/p/src", "/p/src/a", "/p/src/x/b", "/p/srcs", "/p/c"])
            == ["/p/src", "/p/srcs", "/p/c"])
    }
}
