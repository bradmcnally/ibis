import AppKit
import Foundation

@main struct RegionSelectionTest {
  @MainActor static func main() {
    let studio = Studio()
    studio.pages = (0..<2).map { PageEntry(id: $0, recommended: .standard, current: .standard) }
    studio.setLayout(.spreads)
    let first = CGRect(x: 0.1, y: 0.1, width: 0.3, height: 0.3)
    let second = CGRect(x: 0.2, y: 0.2, width: 0.4, height: 0.4)
    studio.regionTreatment = .photo
    studio.addRegion(first, to: 0)
    let id1 = studio.selectedRegion!.id
    studio.regionTreatment = .drawing
    studio.addRegion(second, to: 0)
    let id2 = studio.selectedRegion!.id
    precondition(id1 != id2)
    studio.selectRegion(id1, on: 0)
    studio.deleteSelectedRegion()
    precondition(studio.adjustment.regions.map(\.id) == [id2] && studio.selectedRegionID == nil)
    studio.selectRegion(id2, on: 0)
    studio.addRegion(first, to: 1)
    let id3 = studio.selectedRegion!.id
    precondition(studio.selected == 1 && id3 != id2)
    studio.select(0)
    precondition(studio.adjustment.regions.map(\.id) == [id2] && studio.selectedRegionID == nil)
    studio.selectRegion(id2, on: 0)
    studio.reset()
    precondition(studio.adjustment.regions.isEmpty && studio.selectedRegionID == nil)
    studio.select(1)
    precondition(studio.adjustment.regions.map(\.id) == [id3])
    studio.selectRegion(id3, on: 1)
    studio.clearRegions()
    precondition(studio.adjustment.regions.isEmpty && studio.selectedRegionID == nil)
    print("Region selection, targeted deletion, spread isolation, reset and clear verified.")
  }
}
