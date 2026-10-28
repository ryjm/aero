import Testing
@testable import UrgitKit

@Test func commitSubjectShortensTheHashesInSubjectsFromAShip() {
    #expect(
        CommitSubject.shortened("import from ~dister-littel-wolfur %fuel at 0vj.vgd0c.gnv8f.ov94b.3vgfo.8pcvr.q1j9k.okcbl.66cdn.j1fsr.0jv1a")
            == "import from ~dister-littel-wolfur %fuel at 0vj.vgd0c…"
    )
    #expect(
        CommitSubject.shortened("sync from dister %lift 0vb.8ivkc.j8dj1.aoka3.7mcsr.tq18d.prnh1.4lh7h.dadnr.f2oj9.lided")
            == "sync from dister %lift 0vb.8ivkc…"
    )
    #expect(
        CommitSubject.shortened("import from ~dister-littel-wolfur %toil at 0v1a.94p0e.q8f2e.k3au5.uqipj.ounvh.dc5mt.gr0qu.2ukj0.cpuc8.h2jb8")
            == "import from ~dister-littel-wolfur %toil at 0v1a.94p0e…"
    )
}

@Test func commitSubjectShortensEveryHashAndKeepsTheTextAroundIt() {
    #expect(CommitSubject.shortened("0vj.vgd0c.gnv8f") == "0vj.vgd0c…")
    #expect(CommitSubject.shortened("(0vj.vgd0c.gnv8f) then 0v1a.94p0e.q8f2e.k3au5") == "(0vj.vgd0c…) then 0v1a.94p0e…")
    #expect(CommitSubject.shortened("at 0vb.8ivkc.j8dj1.") == "at 0vb.8ivkc….")
    #expect(CommitSubject.shortened("%fuel 0vvvvvv.vgd0c.gnv8f") == "%fuel 0vvvvvv.vgd0c…")
    #expect(CommitSubject.shortened("café 0vj.vgd0c.gnv8f 😀") == "café 0vj.vgd0c… 😀")
    #expect(CommitSubject.shortened("«0vj.vgd0c.gnv8f» 😀0vj.vgd0c.gnv8f") == "«0vj.vgd0c…» 😀0vj.vgd0c…")
}

@Test(arguments: [
    "", "Add ShipRoute", "0v2b", "push 0v2b to main", "0vj.vgd0c", "at 0vj.vgd0c done", "0v.vgd0c.gnv8f",
    "0vvvvvvv.vgd0c.gnv8f", "0vj.vgd0c.gnv8", "0vj.vgd0c.gnv8fz", "0vj.vgd0c.gnv8f.ab", "0vj.vgd0c.gnv8f9",
    "x0vj.vgd0c.gnv8f", "70vj.vgd0c.gnv8f", "0Vj.vgd0c.gnv8f", "0vJ.VGD0C.GNV8F", "0vw.vgd0c.gnv8f", "0vj.vgdwc.gnv8f",
    "0x1f.5a.64", "0vj..vgd0c.gnv8f", "a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1",
    "é0vj.vgd0c.gnv8f", "0vj.vgd0c.gnv8fé", "e\u{301}0vj.vgd0c.gnv8f", "0vj.vgd0c.gnv8f\u{301}", "日0vj.vgd0c.gnv8f",
    "0vj.vgd0c.gnv8f٣", "0vj.vgd0c.gnv8f.é",
])
func commitSubjectLeavesTextThatIsNotALongHashAlone(_ subject: String) {
    #expect(CommitSubject.shortened(subject) == subject)
}
