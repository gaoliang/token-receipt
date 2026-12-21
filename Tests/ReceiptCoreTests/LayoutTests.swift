import Foundation
import ReceiptCore
import Testing
import Thermal

@Test func dimensions() {
    let s = UsageSnapshot.example
    let l = Layout(s, Item.normal)
    #expect([l.table, l.mid, l.graphs, l.foot, l.height] == [237, 403, 480, 640, 760])
    #expect(Layout(s, Item.all).height == 835)
    #expect(Layout(s, Item.normal.subtracting([.activity])).height == 736)
    #expect(Layout(s, []).height == 159)
    let t = Layout(Trip.example, Item.normal)
    #expect([t.table, t.detail, t.mid, t.foot, t.height] == [141, 52, 216, 238, 354])
    #expect(money(s.balance) == "$279.46")
    #expect(percent(s.time) == "70.0%")
    #expect(s.comparison == "消耗慢 18.0 个百分点")
}
@Test func motion() {
    #expect(advance(0) == 0)
    #expect(abs(advance(0.315) - 0.31) < 0.0001)
    #expect(abs(advance(0.675) - 0.68) < 0.0001)
    #expect(advance(1) == 1)
}
