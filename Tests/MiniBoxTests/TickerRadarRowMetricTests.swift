import Testing
@testable import TickerTool

@Suite("A list row shows only a number worth a glance")
struct TickerRadarRowMetricTests {
    @Test("Ids, hashes and numbers already in the title stay out; real quantities stay in")
    func meaningfulMetric() {
        let title = "Build 226: leitura progressiva do Radar"
        #expect(!TickerRadarRow.isMeaningfulMetric("ld6bxe9kv", title: "#86 NO AR · Export"))
        #expect(!TickerRadarRow.isMeaningfulMetric("70kpz0zam", title: "#83 NO AR · Áudio"))
        #expect(!TickerRadarRow.isMeaningfulMetric("226", title: title))
        #expect(!TickerRadarRow.isMeaningfulMetric("Deploy", title: title))
        #expect(!TickerRadarRow.isMeaningfulMetric("", title: title))
        #expect(TickerRadarRow.isMeaningfulMetric("828", title: title))
        #expect(TickerRadarRow.isMeaningfulMetric("35/44", title: "9 WebACLs sem logs"))
        #expect(TickerRadarRow.isMeaningfulMetric("99,4%", title: title))
        #expect(TickerRadarRow.isMeaningfulMetric("820 ms", title: title))
        #expect(TickerRadarRow.isMeaningfulMetric("3,1 s", title: title))
    }
}
