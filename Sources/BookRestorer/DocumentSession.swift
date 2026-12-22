import AppKit
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

struct PageEntry: Identifiable {
  let id: Int

  let recommended: Adjustments
  var current: Adjustments
  var reviewed = false
  var modified: Bool { current != recommended }
}
struct PageAnalysisProgress: Equatable {
  let completed: Int
  let total: Int
  var current: Int { min(completed + 1, total) }
  var label: String {
    completed == total
      ? "Analyzed \(total) of \(total) pages" : "Analyzing page \(current) of \(total)"
  }
}

@MainActor final class Studio: ObservableObject {
  @Published var url: URL?
  @Published var dropTarget = false
  @Published var showExport = false
  var exportConfirmed = false
  var canExport: Bool { url != nil && !pages.isEmpty && !loading && !incomplete && !exporting }
  func requestExport() {
    guard canExport, !showExport else { return }
    exportConfirmed = false
    showExport = true
  }
  func confirmExportOptions() {
    guard showExport, canExport else { return }
    exportConfirmed = true
    showExport = false
  }
  func takeExportConfirmation() -> Bool {
    let confirmed = exportConfirmed
    exportConfirmed = false
    return confirmed
  }
  @Published var showInspector = true
  @Published var sidebarWidth: CGFloat = 190
  @Published var inspectorWidth: CGFloat = 340
  @Published var sidebarVisibility: NavigationSplitViewVisibility = .all
  @Published var focusMode = false
  var savedSidebarVisibility: NavigationSplitViewVisibility = .all
  var savedInspectorVisibility = true
  func toggleFocusMode() {
    guard !pages.isEmpty else { return }
    if focusMode {
      focusMode = false
      sidebarVisibility = savedSidebarVisibility
      showInspector = savedInspectorVisibility
    } else {
      savedSidebarVisibility = sidebarVisibility
      savedInspectorVisibility = showInspector
      showExport = false
      sidebarVisibility = .detailOnly
      showInspector = false
      focusMode = true
    }
  }
  @Published var pages: [PageEntry] = []
  @Published var undoStack: [HistoryEdit] = []
  @Published var redoStack: [HistoryEdit] = []
  var sliderEdit: SliderEdit?
  @Published var straighteningPage: Int?
  @Published var batchSelection: Set<Int> = []
  @Published var reviewFilter = "All"
  var selectedIndices: [Int] {
    let set = batchSelection.filter { pages.indices.contains($0) }
    return set.isEmpty && pages.indices.contains(selected) ? [selected] : set.sorted()
  }
  var reviewCount: Int { pages.filter { $0.reviewed }.count }
  var filteredPages: [PageEntry] {
    switch reviewFilter {
    case "Needs Review": return pages.filter { !$0.reviewed }
    case "Approved": return pages.filter { $0.reviewed }
    default: return pages
    }
  }
  func selectBatch(_ ids: Set<Int>) {
    let valid = ids.filter { pages.indices.contains($0) }
    guard !valid.isEmpty else { return }
    let new = valid.subtracting(batchSelection)
    let target = valid.contains(selected) ? selected : (new.sorted().last ?? valid.sorted().first!)
    select(target)
    batchSelection = valid
  }
  func selectAllVisible() { selectBatch(Set(filteredPages.map(\.id))) }
  var isCurrentPageApproved: Bool {
    pages.indices.contains(selected) && pages[selected].reviewed
  }
  var canApprovePage: Bool {
    pages.indices.contains(selected) && !isCurrentPageApproved
  }
  func approvePage() {
    markReviewed(true, indices: [selected], name: "Approve Page")
  }
  func togglePageApproval() {
    finishSlider()
    let approve = !isCurrentPageApproved
    markReviewed(
      approve, indices: [selected], name: approve ? "Approve Page" : "Mark Page Needs Review")
  }
  func markReviewed(_ value: Bool) {
    markReviewed(
      value, indices: selectedIndices, name: value ? "Approve Selected Pages" : "Mark Needs Review")
  }
  func markReviewed(_ value: Bool, indices: [Int], name: String) {
    finishSlider()
    let changes = indices.compactMap { i -> PageEdit? in
      guard pages.indices.contains(i), pages[i].reviewed != value else { return nil }
      let before = pages[i].reviewed
      let a = pages[i].current
      pages[i].reviewed = value
      return PageEdit(index: i, before: a, after: a, reviewedBefore: before, reviewedAfter: value)
    }
    record(
      HistoryEdit(
        name: name, changes: changes, page: selected, beforeSelection: selectedRegionID,
        afterSelection: selectedRegionID))
  }
  @Published var presets: [NamedPreset] =
    (try? JSONDecoder().decode(
      [NamedPreset].self, from: UserDefaults.standard.data(forKey: "Ibis.presets") ?? Data())) ?? []
  func savePreset() {
    let alert = NSAlert()
    alert.messageText = "Save Preset"
    alert.informativeText =
      "Save the current tonal adjustments, without page-specific regions or geometry."
    let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 250, height: 24))
    input.placeholderString = "Preset name"
    alert.accessoryView = input
    alert.addButton(withTitle: "Save")
    alert.addButton(withTitle: "Cancel")
    alert.window.initialFirstResponder = input
    guard alert.runModal() == .alertFirstButtonReturn else { return }
    let name = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !name.isEmpty else { return }
    presets.removeAll { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    presets.append(NamedPreset(name: name, adjustments: adjustment))
    persistPresets()
  }
  func persistPresets() {
    if let data = try? JSONEncoder().encode(presets) {
      UserDefaults.standard.set(data, forKey: "Ibis.presets")
    }
  }
  func deletePreset(_ id: UUID) {
    presets.removeAll { $0.id == id }
    persistPresets()
  }
  var matchesRecommendation: Bool { adjustment.tonalValues == recommended.tonalValues }
  var matchingSavedPreset: NamedPreset? {
    presets.first { $0.adjustments.tonalValues == adjustment.tonalValues }
  }
  var matchesBuiltInPreset: Bool {
    adjustment.tonalValues == Adjustments.builtInPreset(adjustment.kind)
  }
  var presetTitle: String {
    if matchesRecommendation { return "Recommended · " + recommended.kind.rawValue }
    if let saved = matchingSavedPreset { return saved.name }
    return adjustment.kind.rawValue + (matchesBuiltInPreset ? "" : " · Edited")
  }
  func applyTonalPreset(_ preset: Adjustments, name: String) {
    var a = preset.tonalValues
    a.geometry = adjustment.geometry
    a.regions = adjustment.regions
    change(a, name: name)
  }
  func usePreset(_ preset: NamedPreset) {
    applyTonalPreset(preset.adjustments, name: "Apply Preset")
  }
  func applyBuiltInPreset(_ kind: PageKind) {
    applyTonalPreset(.builtInPreset(kind), name: "Change Preset")
  }
  func applyRecommendedPreset() {
    applyTonalPreset(recommended, name: "Apply Recommended Preset")
  }
  func resetProperty(_ path: WritableKeyPath<Adjustments, Double>, name: String) {
    guard pages.indices.contains(selected), adjustment[keyPath: path] != recommended[keyPath: path]
    else { return }
    if ScanGeometry.isCropAdjustment(path) { showCropGuide() }
    set(path, recommended[keyPath: path], name: "Reset " + name)
  }
  @Published var projectURL: URL?
  var sourceDigest: String?
  var projectSaveTask: Task<Void, Never>?
  var savedRecords: [ProjectPage] = []
  var records: [ProjectPage] {
    pages.map {
      ProjectPage(recommended: $0.recommended, current: $0.current, reviewed: $0.reviewed)
    }
  }
  var isDirty: Bool { !dirtyPages.isEmpty || recovered || options != savedOptions }
  @Published var compression: ExportCompression = .high
  @Published var searchQuery = "" {
    didSet {
      if !DocumentSearch.normalize(searchQuery).isEmpty { startSearchIndex() }
    }
  }
  @Published var searchText: [Int: String] = [:]
  @Published var searchFailures = 0
  @Published var searchIndexed = 0
  @Published var searchIndexing = false
  @Published var findRequested = false
  var searchTask: Task<Void, Never>?
  var searchGeneration = UUID()
  var isSearching: Bool { !DocumentSearch.normalize(searchQuery).isEmpty }
  var searchHits: [PageSearchHit] {
    let matches = DocumentSearch.hits(in: searchText, query: searchQuery)
    guard reviewFilter != "All" else { return matches }
    let ids = Set(filteredPages.map(\.id))
    return matches.filter { ids.contains($0.id) }
  }

  func find() {
    guard !pages.isEmpty else { return }
    if focusMode { toggleFocusMode() }
    sidebarVisibility = .all
    findRequested = true
  }
  func selectSearchResult(_ index: Int) {
    guard pages.indices.contains(index) else { return }
    select(index)
    batchSelection = [index]
  }
  func resetSearch() {
    searchTask?.cancel()
    searchTask = nil
    searchGeneration = UUID()
    searchQuery = ""
    searchText = [:]
    searchFailures = 0
    searchIndexed = 0
    searchIndexing = false
    findRequested = false
  }
  func startSearchIndex() {
    guard let source = url, !pages.isEmpty, !searchIndexing, searchIndexed < pages.count else {
      return
    }
    let generation = searchGeneration
    let count = pages.count
    let start = searchIndexed
    searchIndexing = true
    searchTask = Task.detached(priority: .utility) { [weak self] in
      let document = PDFDocument(url: source)
      for index in start..<count {
        guard !Task.isCancelled else { return }
        let text: String? = autoreleasepool {
          guard let document else { return nil }
          return try? DocumentSearch.text(in: document, source: source, page: index)
        }
        let keepGoing = await MainActor.run { [weak self] in
          guard let self, self.searchGeneration == generation, !Task.isCancelled else {
            return false
          }
          if let text { self.searchText[index] = text } else { self.searchFailures += 1 }
          self.searchIndexed = index + 1
          return true
        }
        if !keepGoing { return }
      }
      await MainActor.run { [weak self] in
        guard let self, self.searchGeneration == generation else { return }
        self.searchIndexing = false
        self.searchTask = nil
        if self.isSearching && self.searchIndexed < self.pages.count { self.startSearchIndex() }
      }
    }
  }

  @Published var selected = 0
  @Published var previews: [Int: PagePreview] = [:]
  var previewCache = PreviewCache()
  func hasCachedPreview(_ index: Int) -> Bool {
    pages.indices.contains(index) && previewCache.peek(index)?.settings == pages[index].current
  }
  @Published var layout: PageLayout = .single
  var visibleIndices: [Int] { layout.indices(containing: selected, count: pages.count) }
  func setLayout(_ newLayout: PageLayout) {
    guard layout != newLayout else { return }
    layout = newLayout
    zoom = 1
    refresh(debounce: false)
  }
  func adjacent(_ direction: Int) -> Int? {
    layout.adjacent(to: selected, count: pages.count, direction: direction)
  }
  func navigate(_ direction: Int) { if let index = adjacent(direction) { select(index) } }
  @Published var regionTreatment: RegionTreatment = .photo
  @Published var selectedRegionID: UUID?
  var selectedRegion: ProtectionRegion? {
    adjustment.regions.first { $0.id == selectedRegionID }
  }
  func selectRegion(_ id: UUID?, on index: Int) {
    guard visibleIndices.contains(index) else { return }
    select(index)
    selectedRegionID = adjustment.regions.first(where: { $0.id == id })?.id
  }
  func addRegion(_ rect: CGRect, to index: Int) {
    guard visibleIndices.contains(index) else { return }
    select(index)
    var a = adjustment
    let region = ProtectionRegion(rect: rect, treatment: regionTreatment)
    a.regions.append(region)
    change(a, name: "Add Region", selectRegion: region.id)
  }
  func deleteRegion(_ id: UUID) {
    var a = adjustment
    guard a.regions.contains(where: { $0.id == id }) else { return }
    a.regions.removeAll { $0.id == id }
    change(a, name: "Delete Region")
  }
  func deleteSelectedRegion() {
    if let id = selectedRegionID { deleteRegion(id) }
  }
  func clearRegions() {
    var a = adjustment
    a.regions = []
    change(a, name: "Clear Regions")
  }
  func autoDeskew() {
    guard let source = previews[selected]?.original else { return }
    if let angle = Restorer.suggestedDeskew(source) {
      set(\.geometry.angle, angle, name: "Auto Straighten")
    } else {
      error =
        "No confident horizontal alignment was detected. Adjust Straighten manually if needed."
    }
  }
  func autoCrop() {
    guard let source = previews[selected]?.original else { return }
    var g = adjustment.geometry.withoutCrop
    guard let aligned = try? g.apply(source), let crop = Restorer.suggestedCrop(aligned) else {
      error = "No definite dark scanner border was detected. You can crop manually."
      return
    }
    g.left = crop.left
    g.right = crop.right
    g.top = crop.top
    g.bottom = crop.bottom
    showCropGuide()
    set(\.geometry, g, name: "Auto Crop")
  }
  @Published var loading = false
  @Published var pageAnalysisProgress: PageAnalysisProgress?
  @Published var processing = false
  @Published var exporting = false
  @Published var progress = 0
  @Published var error: String?
  @Published var exportMessage: String?
  @Published var compare = 0.50
  @Published var showCropBoundary = false
  var modeBeforeMask = "Compare"
  @Published var previewMode = "Compare" {
    didSet {
      if previewMode == "Mask", oldValue != "Mask" { modeBeforeMask = oldValue }
      if previewMode == "Original" || previewMode == "Mask" { showCropBoundary = false }
    }
  }
  func finishMaskEditing() {
    if previewMode == "Mask" { previewMode = modeBeforeMask }
  }
  func showCropGuide() {
    if previewMode == "Original" || previewMode == "Mask" { previewMode = "Restored" }
    if !showCropBoundary { showCropBoundary = true }
  }
  func resetCrop() {
    showCropGuide()
    set(\.geometry, adjustment.geometry.withoutCrop, name: "Reset Crop")
  }
  func resetAlignment() {
    var g = adjustment.geometry
    g.angle = 0
    g.bendLeft = 0
    g.bendRight = 0
    set(\.geometry, g, name: "Reset Alignment")
  }
  @Published var zoom = 1.0
  func zoomIn() { zoom = min(4, zoom * 1.25) }
  func zoomOut() { zoom = max(1, zoom / 1.25) }
  @Published var exportSize = 3200
  @Published var searchable = true
  var revision = 0
  var previewTask: Task<Void, Never>?
  var adjustment: Adjustments {
    pages.indices.contains(selected) ? pages[selected].current : .standard
  }
  var recommended: Adjustments {
    pages.indices.contains(selected) ? pages[selected].recommended : .standard
  }
  func choose() {
    let p = IbisOpenPanel.make()
    if p.runModal() == .OK, let u = p.url { openFile(u) }
  }
  func select(_ index: Int) {
    guard pages.indices.contains(index) else { return }
    if selected == index { return }
    finishSlider()
    let sameSpread = visibleIndices.contains(index)
    selected = index
    batchSelection = [index]
    selectedRegionID = nil
    if !sameSpread {
      zoom = 1
      refresh(debounce: false)
    }
  }
  func change(_ a: Adjustments, name: String = "Adjust Page", selectRegion: UUID? = nil) {
    finishSlider()
    guard pages.indices.contains(selected), a != adjustment else { return }
    let before = adjustment
    let oldSelection = selectedRegionID
    let wasReviewed = pages[selected].reviewed
    pages[selected].current = a
    pages[selected].reviewed = false
    let wanted = selectRegion ?? oldSelection
    selectedRegionID = a.regions.first(where: { $0.id == wanted })?.id
    record(
      HistoryEdit(
        name: name,
        changes: [
          PageEdit(
            index: selected, before: before, after: a, reviewedBefore: wasReviewed,
            reviewedAfter: false)
        ],
        page: selected, beforeSelection: oldSelection, afterSelection: selectedRegionID))
    refresh()
  }
  func set<T>(_ key: WritableKeyPath<Adjustments, T>, _ value: T, name: String = "Adjust Page") {
    var a = adjustment
    a[keyPath: key] = value
    change(a, name: name)
  }
  func reset() { change(recommended, name: "Reset Page") }

  @Published var totalPages = 0
  var incomplete: Bool { pages.count < totalPages }
  var analysisID = UUID()
  var analysisTask: Task<Void, Never>?
  var thumbnails: ThumbnailCache?
  @Published var placeholders = [Int: CGImage]()
  var placeholderTask: Task<Void, Never>?
  var digestTask: Task<Void, Never>?
  var opening: Task<Void, Never>?
  @Published var verifying = false
  var exportTask: Task<Void, Never>?
  @Published var estimate = ""
  @Published var dirtyPages = Set<Int>()
  @Published var recovered = false
  var recoveryURL = Recovery.directory.appendingPathComponent(UUID().uuidString + ".ibis")
  @Published var savedOptions = ProjectOptions()
  var options: ProjectOptions {
    ProjectOptions(size: exportSize, ocr: searchable, quality: compression)
  }
  var suspended = false
  var closed = false
}

extension Studio {
  func cancelOpen() {
    opening?.cancel()
    opening = nil
    verifying = false
  }
  func openFile(_ u: URL, recovery: Bool = false) {
    guard !closed, !exporting, !suspended else { return }
    cancelOpen()
    guard u.pathExtension.lowercased() == "ibis" else {
      load(u)
      return
    }
    verifying = true
    error = nil
    opening = Task.detached(priority: .userInitiated) { [weak self] in
      do {
        let project = try IbisProject.read(u)
        let stored = URL(fileURLWithPath: project.sourcePath)
        let sibling = u.deletingLastPathComponent().appendingPathComponent(stored.lastPathComponent)
        var source = [stored, sibling].first { project.matches($0) }
        try Task.checkCancellation()
        if source == nil {
          let found = await MainActor.run { () -> URL? in
            guard !Task.isCancelled else { return nil }
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.pdf]
            panel.message = "Locate the original PDF for this Ibis project."
            return panel.runModal() == .OK ? panel.url : nil
          }
          guard let found else { throw CancellationError() }
          guard project.matches(found) else { throw ProjectError.sourceMismatch }
          source = found
        }
        guard let source else { throw ProjectError.invalid }
        await self?.acceptProject(project, source, u, recovery)
      } catch { await self?.openFailed(error) }
    }
  }
  func acceptProject(_ project: IbisProject, _ source: URL, _ file: URL, _ recovery: Bool) {
    guard !Task.isCancelled else { return }
    verifying = false
    load(
      source, project: project, projectFile: recovery ? nil : file, recovery: recovery ? file : nil)
  }
  func openFailed(_ failure: Error) {
    guard !Task.isCancelled else { return }
    if !(failure is CancellationError) { error = failure.localizedDescription }
    verifying = false
  }
  func load(_ u: URL, project: IbisProject? = nil, projectFile: URL? = nil, recovery: URL? = nil) {
    guard !closed, !exporting, !suspended else { return }
    guard let doc = CGPDFDocument(u as CFURL), doc.isUnlocked, doc.numberOfPages > 0,
      project == nil || project?.totalPages == doc.numberOfPages,
      (try? Restorer.render(doc, index: 0, maxDimension: 64)) != nil
    else {
      error = RestoreError.page.localizedDescription
      return
    }
    guard prepareClose() else { return }
    endSession()
    closed = false
    suspended = false
    error = nil
    totalPages = doc.numberOfPages
    thumbnails = ThumbnailCache(u)
    url = u
    projectURL = projectFile
    sourceDigest = project?.sourceDigest
    recoveryURL = recovery ?? Recovery.directory.appendingPathComponent(UUID().uuidString + ".ibis")
    recovered = recovery != nil
    dirtyPages = []
    savedRecords = project?.pages ?? []
    pages = savedRecords.enumerated().map {
      PageEntry(
        id: $0.offset, recommended: $0.element.recommended, current: $0.element.current,
        reviewed: $0.element.reviewed)
    }
    selected = project?.selected ?? 0
    batchSelection = pages.isEmpty ? [] : [selected]
    selectedRegionID = nil
    zoom = 1
    reviewFilter = "All"
    showCropBoundary = false
    sliderEdit = nil
    straighteningPage = nil
    undoStack = []
    redoStack = []
    placeholders = [:]
    previews = [:]
    processing = false
    previewCache.removeAll()
    exportMessage = nil
    if let project {
      layout = PageLayout(rawValue: project.layout) ?? .single
      previewMode = project.previewMode
      exportSize = project.exportSize
      searchable = project.searchable
      compression = project.compression
    } else {
      digestTask = Task.detached(priority: .utility) { [weak self] in
        do {
          let digest = try IbisProject.digest(u)
          await self?.finishDigest(digest, nil)
        } catch { await self?.finishDigest(nil, error) }
      }
    }
    savedOptions = options
    RecentDocuments.note(projectFile ?? u)
    if !pages.isEmpty { refresh(debounce: false) }
    resumeAnalysis()
  }
  func finishDigest(_ digest: String?, _ failure: Error?) {
    guard !Task.isCancelled else { return }
    digestTask = nil
    sourceDigest = digest
    if let failure {
      error = failure.localizedDescription
    } else if isDirty {
      scheduleProjectSave()
    }
  }
}
