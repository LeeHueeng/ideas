import XCTest
@testable import ideas

final class AnnouncementExtractorTests: XCTestCase {
    func testExtractKoreanFields() {
        let text = """
        2026 대학생 ESG 아이디어 공모전

        주최: 한국 ESG 협회
        주관: 한국대학생연합회
        주제: 환경/사회/지배구조 개선 아이디어
        참가 대상: 전국 대학(원)생
        제출물: 기획서 1부, 발표자료 1부
        심사 기준: 창의성, 실현 가능성, 사회적 파급력
        일정: 2026.06.01 ~ 2026.07.15
        제한: 타 공모전 출품작 제외
        """
        let a = AnnouncementExtractor.extract(from: text, filename: "esg.pdf")
        XCTAssertEqual(a.title, "2026 대학생 ESG 아이디어 공모전")
        XCTAssertTrue(a.host.contains("ESG"))
        XCTAssertTrue(a.criteria.contains("창의성"))
        XCTAssertTrue(a.schedule.contains("2026"))
    }
}
