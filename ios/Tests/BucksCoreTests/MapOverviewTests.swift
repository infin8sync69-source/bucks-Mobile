import Testing
import Foundation
@testable import BucksCore

@Suite struct MapOverviewTests {
    let gonikoppal = LatLng(12.186, 75.926)
    let virajpet = LatLng(12.196, 75.804)
    let kochi = LatLng(10.159, 76.404)
    let pune = LatLng(18.559, 73.787)
    let mountainView = LatLng(37.422, -122.084)

    @Test func keepsEveryPageAcrossIndia() {
        let pts = [gonikoppal, virajpet, kochi, pune]
        #expect(overviewFrame(pts) == pts)
    }

    @Test func leavesOutOnePageOnAnotherContinent() {
        #expect(overviewFrame([gonikoppal, virajpet, kochi, pune, mountainView]) == [gonikoppal, virajpet, kochi, pune])
    }

    @Test func keepsEverythingWhenThePagesAreSplitEvenly() {
        let pts = [gonikoppal, virajpet, mountainView, LatLng(37.4, -122.1)]
        #expect(overviewFrame(pts) == pts)
    }

    @Test func twoOrFewerPointsAreKeptAsTheyAre() {
        #expect(overviewFrame([gonikoppal, mountainView]) == [gonikoppal, mountainView])
        #expect(overviewFrame([]).isEmpty)
    }

    @Test func pinLetterIsTheFirstLetterOrDigit() {
        #expect(pinLetter("hill view bakery") == "H")
        #expect(pinLetter("  7 Hills Cafe") == "7")
        #expect(pinLetter("(കട)") == "ക")
        #expect(pinLetter("  --  ") == "•")
    }

    @Test func aSpotDecodesFromTheServerAndBecomesAHit() throws {
        let json = #"[{"id":"a1","kind":"BUSINESS","title":"Hill View Bakery","category":"Bakery","photo_url":"https://x.test/p.jpg","online":true,"trust_up":3,"trust_down":0,"details":{},"owner_id":"o1","owner_name":"Gouri","lat":12.186,"lng":75.926}]"#
        let d = JSONDecoder(); d.keyDecodingStrategy = .convertFromSnakeCase
        let spots = try d.decode([MapSpot].self, from: Data(json.utf8))
        #expect(spots.first?.at == LatLng(12.186, 75.926))
        let hit = try #require(spots.first?.hit)
        #expect(hit.title == "Hill View Bakery" && hit.photoUrl == "https://x.test/p.jpg" && hit.online && hit.trustUp == 3)
    }
}
