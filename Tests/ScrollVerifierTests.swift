import XCTest
import AppKit
@testable import looklook

final class ScrollVerifierTests: XCTestCase {

    private func render(_ name: String) throws -> CGImage {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/scroll/renders/\(name).png")
        guard let data = try? Data(contentsOf: url), let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw XCTSkip("缺少渲染样本 \(name)")
        }
        return image
    }

    private func crop(_ image: CGImage, top: Int, height: Int) -> CGImage {
        image.cropping(to: CGRect(x: 0, y: top, width: image.width, height: height))!
    }

    /// 平面默认按原分辨率取，位移单位就是帧像素
    private func planeOffset(_ pixels: Int, frameWidth: Int) -> Int { pixels }

    /// 真位移必须被验证通过，错位移必须被拒
    func testVerifiesTrueOffsetOnly() throws {
        let page = try render("translucent-nav-full")
        let height = 982
        let previous = crop(page, top: 0, height: height)
        let current = crop(page, top: 282, height: height)
        let plan = try XCTUnwrap(ScrollOffsetVerifier.plan(current: current, previous: previous))

        let trueOffset = planeOffset(282, frameWidth: page.width)
        XCTAssertEqual(ScrollOffsetVerifier.verdict(plan, offset: trueOffset), .verified, "真位移没通过验证")

        for wrong in [trueOffset - 60, trueOffset - 12, trueOffset + 12, trueOffset + 60] {
            XCTAssertNotEqual(ScrollOffsetVerifier.verdict(plan, offset: wrong), .verified,
                              "位移 \(wrong) 不该通过验证")
        }
    }

    /// 周期性卡片页：真位移通过，相邻周期也可能通过——这正是需要先验裁决的场景
    func testPeriodicPageAllowsNeighbourPeriods() throws {
        let page = try render("card-list-full")
        let height = 982
        let previous = crop(page, top: 0, height: height)
        let current = crop(page, top: 282, height: height)
        let plan = try XCTUnwrap(ScrollOffsetVerifier.plan(current: current, previous: previous))

        let trueOffset = planeOffset(282, frameWidth: page.width)
        XCTAssertEqual(ScrollOffsetVerifier.verdict(plan, offset: trueOffset), .verified)

        let runs = ScrollOffsetVerifier.verifiedRuns(plan, range: trueOffset - 120...trueOffset + 120)
        print("卡片页验证段 \(runs.map { $0.first ?? 0 })-\(runs.map { $0.last ?? 0 })")
        XCTAssertGreaterThanOrEqual(runs.count, 1)
    }

    /// 性能：真机尺寸（2200×1964）单帧建计划 + 扫 300 个位移的耗时
    func testSweepCostAtRetinaSize() throws {
        let page = try render("translucent-nav-full")
        let previous = crop(page, top: 0, height: 1964)
        let current = crop(page, top: 282, height: 1964)

        let start = CFAbsoluteTimeGetCurrent()
        guard let plan = ScrollOffsetVerifier.plan(current: current, previous: previous) else {
            return XCTFail("建计划失败")
        }
        let built = CFAbsoluteTimeGetCurrent()
        let runs = ScrollOffsetVerifier.verifiedRuns(plan, range: 1...300, step: 2)
        let swept = CFAbsoluteTimeGetCurrent()
        print(String(format: "验证器耗时：计划 %.1f ms，扫 300 位移 %.1f ms，段 %d",
                     (built - start) * 1000, (swept - built) * 1000, runs.count))
        XCTAssertLessThan((built - start + swept - built) * 1000, 400, "单帧验证耗时过长")
    }
}
