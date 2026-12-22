import AppKit
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

/// Windowed panel edges are overlaid on the editor, rather than clipping
/// the document to a split-view column. Dragging still changes their widths.
private final class PanelResizeState: ObservableObject {
  var initialWidth: CGFloat?
}

private struct PanelResizeHandle: View {
  let width: CGFloat
  let isLeft: Bool
  let adjust: (CGFloat) -> Void
  @StateObject private var drag = PanelResizeState()
  var body: some View {
    Rectangle().fill(.clear)
      .frame(width: 8)
      .contentShape(Rectangle())
      .overlay {
        Rectangle().fill(Color(nsColor: .separatorColor)).frame(width: 1).allowsHitTesting(false)
      }
      .gesture(
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
          .onChanged { value in
            if drag.initialWidth == nil { drag.initialWidth = width }
            adjust(
              (drag.initialWidth ?? width)
                + (isLeft ? value.translation.width : -value.translation.width))
          }
          .onEnded { _ in drag.initialWidth = nil }
      )
      .onHover { hovering in
        if hovering { NSCursor.resizeLeftRight.set() } else { NSCursor.arrow.set() }
      }
      .accessibilityLabel(isLeft ? "Resize sidebar" : "Resize inspector")
      .accessibilityAdjustableAction { direction in
        switch direction {
        case .increment: adjust(width + 10)
        case .decrement: adjust(width - 10)
        @unknown default: break
        }
      }
  }
}

private struct GlassCapsule: ViewModifier {
  var interactive: Bool
  var reduceTransparency: Bool
  @ViewBuilder func body(content: Content) -> some View {
    if #available(macOS 26.0, *), !reduceTransparency {
      content.glassEffect(.regular.interactive(interactive), in: Capsule())
    } else {
      content.background {
        if reduceTransparency {
          Capsule().fill(Color(nsColor: .windowBackgroundColor))
        } else {
          Capsule().fill(.regularMaterial)
        }
      }
      .overlay {
        Capsule().strokeBorder(.primary.opacity(0.15), lineWidth: 1).allowsHitTesting(false)
      }
      .shadow(color: .black.opacity(0.15), radius: 3, y: 1)
    }
  }
}

private struct FocusToolbarVisibility: ViewModifier {
  let hidden: Bool
  func body(content: Content) -> some View {
    content
      .opacity(hidden ? 0 : 1)
      .disabled(hidden)
      .allowsHitTesting(!hidden)
      .accessibilityHidden(hidden)
      .transaction { transaction in
        transaction.animation = nil
        transaction.disablesAnimations = true
      }
  }
}

struct StudioView: View {
  @StateObject var model = Studio()
  @FocusState private var searchFocused: Bool
  @Environment(\.accessibilityReduceTransparency) var reduceTransparency
  private var exportBarHeight: CGFloat {
    (model.exporting || model.incomplete || model.verifying) ? 34 : 0
  }
  private var sidebarShown: Bool { model.sidebarVisibility != .detailOnly && !model.focusMode }
  private func sidebarWidth(in width: CGFloat) -> CGFloat {
    sidebarShown
      ? min(model.sidebarWidth, max(140, width - (model.showInspector ? 310 : 0) - 320)) : 0
  }
  var windowTitle: String {
    guard !model.focusMode else { return "" }
    return model.projectURL?.deletingPathExtension().lastPathComponent ?? model.url?
      .deletingPathExtension().lastPathComponent ?? "Ibis"
  }
  var windowSubtitle: String {
    guard !model.focusMode, !model.pages.isEmpty else { return "" }
    var parts = [pageStatus, "\(model.reviewCount) approved"]
    if model.selectedIndices.count > 1 { parts.append("\(model.selectedIndices.count) selected") }
    if model.isDirty { parts.append("Unsaved") }
    if model.processing && !model.exporting { parts.append("Updating preview…") }
    return parts.joined(separator: " · ")
  }
  var body: some View {
    GeometryReader { proxy in
      let left = sidebarWidth(in: proxy.size.width)
      let right =
        model.showInspector && !model.focusMode
        ? min(model.inspectorWidth, max(310, proxy.size.width - left - 320)) : 0
      ZStack {
        workspace(left: left, right: right, availableHeight: proxy.size.height)
        HStack(spacing: 0) {
          if left > 0 {
            sidebar
              .frame(width: left)
              .frame(maxHeight: .infinity)
              .background { panelMaterial }
              .clipShape(Rectangle())
              .overlay(alignment: .trailing) {
                PanelResizeHandle(width: left, isLeft: true) {
                  model.sidebarWidth = min(280, max(140, $0))
                }
                .offset(x: 4)
              }
          }
          Spacer(minLength: 0)
          if right > 0 {
            inspector
              .frame(width: right)
              .frame(maxHeight: .infinity)
              .background { panelMaterial }
              .clipShape(Rectangle())
              .overlay(alignment: .leading) {
                PanelResizeHandle(width: right, isLeft: false) {
                  model.inspectorWidth = min(450, max(310, $0))
                }
                .offset(x: -4)
              }
          }
        }
      }
    }
    .focusedSceneValue(\.ibisStudio, model)
    .navigationTitle(windowTitle)
    .navigationSubtitle(windowSubtitle)
    .toolbar {
      // Keep the same toolbar item identities and intrinsic sizes when
      // entering/exiting focus. Rebuilding the entire toolbar makes
      // AppKit animate the principal segmented control through new sizes.
      if #available(macOS 26.0, *) {
        ToolbarItem(placement: .navigation) { sidebarToolbarButton }
          .sharedBackgroundVisibility(model.focusMode ? .hidden : .automatic)
        ToolbarItemGroup(placement: .principal) { previewSelector }
          .sharedBackgroundVisibility(model.focusMode ? .hidden : .automatic)
        ToolbarItem(placement: .primaryAction) {
          zoomControls.modifier(FocusToolbarVisibility(hidden: model.focusMode))
        }
        .sharedBackgroundVisibility(.hidden)
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItem(placement: .primaryAction) { inspectorToolbarButton }
          .sharedBackgroundVisibility(model.focusMode ? .hidden : .automatic)
      } else {
        ToolbarItem(placement: .navigation) { sidebarToolbarButton }
        ToolbarItemGroup(placement: .principal) { previewSelector }
        ToolbarItem(placement: .primaryAction) {
          zoomControls.modifier(FocusToolbarVisibility(hidden: model.focusMode))
        }
        ToolbarItem(placement: .primaryAction) { inspectorToolbarButton }
      }
    }
    .toolbar(.visible, for: .windowToolbar)
    .toolbarBackground(.regularMaterial, for: .windowToolbar)
    .toolbarBackground(.visible, for: .windowToolbar)
    .background(StudioKeyMonitor(model: model))
    .background(LaunchFilePicker(model: model))
    .frame(minWidth: 880, minHeight: 560)
    .onDrop(of: [UTType.fileURL], isTargeted: $model.dropTarget) { providers in
      guard let provider = providers.first else { return false }
      _ = provider.loadObject(ofClass: URL.self) { url, _ in
        if let url, ["pdf", "ibis"].contains(url.pathExtension.lowercased()) {
          DispatchQueue.main.async { model.openFile(url) }
        }
      }
      return true
    }
    .sheet(
      isPresented: $model.showExport,
      onDismiss: {
        if model.takeExportConfirmation() { model.export() }
      }
    ) { exportOptions }
    .alert(
      "Restoration",
      isPresented: Binding(
        get: { model.url != nil && model.error != nil }, set: { if !$0 { model.error = nil } })
    ) {
      Button("OK") { model.error = nil }
    } message: {
      Text(model.error ?? "")
    }
    .onOpenURL { model.openFile($0) }
    .modifier(ProjectAutosave(model: model))
  }

  var sidebar: some View {
    VStack(spacing: 0) {
      if model.isSearching {
        searchResults
      } else {
        SidebarThumbnailList(model: model)
      }
      if !model.pages.isEmpty {
        sidebarBottomBar
      }
    }
  }

  private var sidebarBottomBar: some View {
    HStack(spacing: 6) {
      HStack(spacing: 5) {
        Image(systemName: "magnifyingglass")
          .foregroundStyle(.secondary)
        TextField("Search", text: $model.searchQuery)
          .textFieldStyle(.plain)
          .focused($searchFocused)
          .onSubmit {
            if let first = model.searchHits.first {
              model.selectSearchResult(first.id)
              searchFocused = false
            }
          }
          .accessibilityLabel("Search document text")
        if !model.searchQuery.isEmpty {
          Button {
            model.searchQuery = ""
            searchFocused = true
          } label: {
            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
          }
          .buttonStyle(.plain)
          .accessibilityLabel("Clear search")
        }
      }
      .padding(6)
      .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
      .frame(minWidth: 48)
      Menu {
        Picker("Review Filter", selection: $model.reviewFilter) {
          ForEach(["All", "Needs Review", "Approved"], id: \.self) { Text($0).tag($0) }
        }
        .pickerStyle(.inline)
      } label: {
        Image(
          systemName: model.reviewFilter == "All"
            ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill"
        )
        .font(.system(size: 15))
        .foregroundStyle(model.reviewFilter == "All" ? Color.secondary : Color.accentColor)
      }
      .menuStyle(.borderlessButton)
      .menuIndicator(.hidden)
      .fixedSize()
      .help("Filter pages: \(model.reviewFilter)")
      .accessibilityLabel("Filter pages")
      .accessibilityValue(model.reviewFilter)
    }
    .padding(8)
    .background { panelMaterial }
    .overlay(alignment: .top) { Divider() }
    .clipShape(Rectangle())
    .onAppear {
      if model.findRequested {
        searchFocused = true
        model.findRequested = false
      }
    }
    .onChange(of: model.findRequested) { _, requested in
      if requested {
        searchFocused = true
        model.findRequested = false
      }
    }
  }

  var searchResults: some View {
    let hits = model.searchHits
    return VStack(alignment: .leading, spacing: 0) {
      VStack(alignment: .leading, spacing: 4) {
        Text("\(hits.count) matching \(hits.count == 1 ? "page" : "pages")")
          .font(.caption).foregroundStyle(.secondary)
        if model.searchIndexing {
          ProgressView(value: Double(model.searchIndexed), total: Double(max(1, model.pages.count)))
          Text("Indexing \(model.searchIndexed) of \(model.pages.count) pages")
            .font(.caption2).foregroundStyle(.secondary)
        }
        if model.searchFailures > 0 {
          Text(
            "Couldn't read text on \(model.searchFailures) \(model.searchFailures == 1 ? "page" : "pages")."
          )
          .font(.caption2).foregroundStyle(.secondary)
        }
      }
      .padding(.horizontal, 10)
      .padding(.bottom, 8)
      if hits.isEmpty {
        Text(model.searchIndexing ? "Searching document…" : "No matching pages")
          .font(.callout).foregroundStyle(.secondary)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ScrollViewReader { reader in
          ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
              ForEach(hits) { hit in
                let page = model.pages[hit.id]
                let selected = model.selected == hit.id
                Button {
                  model.selectSearchResult(hit.id)
                  searchFocused = false
                } label: {
                  HStack(alignment: .top, spacing: 8) {
                    ThumbnailView(cache: model.thumbnails, index: page.id)
                      .overlay(alignment: .bottomTrailing) {
                        if page.reviewed { SidebarApprovalBadge(size: 11).padding(2) }
                      }
                      .frame(width: 32, height: 44)
                      .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                      Text("Page \(hit.id+1)").font(.callout.weight(.medium))
                      Text(hit.snippet).font(.caption).lineLimit(4)
                    }
                    Spacer(minLength: 0)
                  }
                  .foregroundStyle(
                    selected ? Color(nsColor: .alternateSelectedControlTextColor) : Color.primary
                  )
                  .padding(6)
                  .frame(maxWidth: .infinity, alignment: .leading)
                  .background {
                    if selected {
                      RoundedRectangle(cornerRadius: 6)
                        .fill(Color(nsColor: .selectedContentBackgroundColor))
                    }
                  }
                  .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(
                  "Page \(hit.id+1)\(page.reviewed ? ", approved":""). \(hit.snippet)"
                )
                .accessibilityAddTraits(selected ? [.isSelected] : [])
                .id(hit.id)
              }
            }
            .padding(.horizontal, 10)
          }
          .modifier(PanelScrollChrome())
          .onChange(of: model.selected) { _, id in
            if model.searchHits.contains(where: { $0.id == id }) { reader.scrollTo(id) }
          }
        }
      }
    }
  }

  @ViewBuilder private var panelMaterial: some View {
    if reduceTransparency {
      Color(nsColor: .windowBackgroundColor)
    } else {
      Rectangle().fill(.regularMaterial)
        .overlay(Color(nsColor: .windowBackgroundColor).opacity(0.16))
    }
  }

  private var sidebarToolbarButton: some View {
    Button {
      model.sidebarVisibility = sidebarShown ? .detailOnly : .all
    } label: {
      Label("Sidebar", systemImage: "sidebar.left")
    }
    .help(sidebarShown ? "Hide Sidebar" : "Show Sidebar")
    .modifier(FocusToolbarVisibility(hidden: model.focusMode))
  }

  private var previewSelector: some View {
    Picker("Preview", selection: $model.previewMode) {
      Text("Original").tag("Original")
      Text("Compare").tag("Compare")
      Text("Restored").tag("Restored")
      Text("Regions").tag("Mask")
    }
    .pickerStyle(.segmented)
    .labelsHidden()
    .controlSize(.regular)
    .fixedSize(horizontal: true, vertical: true)
    .disabled(model.pages.isEmpty)
    .modifier(FocusToolbarVisibility(hidden: model.focusMode))
  }

  private var inspectorToolbarButton: some View {
    Button {
      model.showInspector.toggle()
    } label: {
      Label("Inspector", systemImage: "sidebar.right")
    }
    .help(model.showInspector ? "Hide Inspector" : "Show Inspector")
    .modifier(FocusToolbarVisibility(hidden: model.focusMode))
  }

  private var zoomControls: some View {
    HStack(spacing: 0) {
      Button(action: model.zoomOut) {
        Image(systemName: "minus.magnifyingglass")
          .frame(width: 32, height: 28)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Zoom Out")
      .disabled(model.pages.isEmpty || model.zoom <= 1)
      .help("Zoom Out (− or ⌘−)")

      zoomMenu
        .frame(minWidth: 46)
        .disabled(model.pages.isEmpty)

      Button(action: model.zoomIn) {
        Image(systemName: "plus.magnifyingglass")
          .frame(width: 32, height: 28)
          .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel("Zoom In")
      .disabled(model.pages.isEmpty || model.zoom >= 4)
      .help("Zoom In (+ or ⌘+)")
    }
    .padding(.horizontal, 4)
    .frame(height: 32)
    .modifier(GlassCapsule(interactive: false, reduceTransparency: reduceTransparency))
    .fixedSize()
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Zoom controls")
  }

  var zoomMenu: some View {
    Menu {
      Button("Fit to Window") { model.zoom = 1 }
      ForEach([1.25, 1.5, 2.0, 3.0, 4.0], id: \.self) { zoom in
        Button("\(Int(zoom * 100))%") { model.zoom = zoom }
      }
    } label: {
      Text("\(Int((model.zoom * 100).rounded()))%")
        .monospacedDigit()
    }
    .menuStyle(.borderlessButton)
    .menuIndicator(.hidden)
    .fixedSize()
    .help("Zoom percentage relative to Fit to Window")
  }

  @ViewBuilder private var openPDFButton: some View {
    if #available(macOS 26.0, *), !reduceTransparency {
      Button("Open PDF…", action: model.choose)
        .buttonStyle(.glass)
        .controlSize(.large)
    } else {
      Button("Open PDF…", action: model.choose)
        .buttonStyle(.bordered)
        .controlSize(.large)
    }
  }

  func workspace(left: CGFloat, right: CGFloat, availableHeight: CGFloat) -> some View {
    ZStack(alignment: .bottom) {
      GeometryReader { proxy in
        if model.loading && model.pages.isEmpty {
          VStack(alignment: .leading, spacing: 8) {
            if let progress = model.pageAnalysisProgress {
              ProgressView(value: Double(progress.completed), total: Double(progress.total)) {
                Text(progress.label).monospacedDigit()
              }
              .progressViewStyle(.linear)
            } else {
              ProgressView("Opening PDF…")
                .progressViewStyle(.linear)
            }
          }
          .frame(width: 260)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .padding(.leading, left).padding(.trailing, right)
        } else if !model.visibleIndices.isEmpty {
          pageCanvas(
            in: proxy.size,
            insets: CanvasInsets(
              top: max(0, proxy.size.height - availableHeight), left: left,
              bottom: exportBarHeight, right: right))
        } else if model.url != nil && model.processing {
          ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.leading, left).padding(.trailing, right)
        } else {
          ContentUnavailableView {
            Image(nsImage: NSApp.applicationIconImage)
              .resizable()
              .renderingMode(.original)
              .scaledToFit()
              .frame(width: 144, height: 144)
              .accessibilityHidden(true)
          } description: {
            Text("Open or drop a PDF to restore its pages.")
          } actions: {
            openPDFButton
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity)
          .padding(.leading, left).padding(.trailing, right)
        }
      }
      .overlay(alignment: .top) {
        GeometryReader { geometry in
          let height = max(0, geometry.size.height - availableHeight)
          if height > 0 {
            Rectangle()
              .fill(
                reduceTransparency
                  ? AnyShapeStyle(Color(nsColor: .windowBackgroundColor))
                  : AnyShapeStyle(.regularMaterial)
              )
              .overlay(Color.primary.opacity(0.055))
              .overlay(alignment: .bottom) {
                Rectangle().fill(Color.primary.opacity(0.09)).frame(height: 1)
              }
              .frame(height: height)
              .frame(maxWidth: .infinity, alignment: .top)
          }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
      }
      .background(Color(nsColor: .underPageBackgroundColor))
      .ignoresSafeArea(.container, edges: .top)
      if exportBarHeight > 0 {
        HStack(spacing: 12) {
          if model.exporting {
            ProgressView(value: Double(model.progress), total: Double(max(1, model.pages.count)))
              .frame(width: 110)
            Text("Exporting \(model.progress) of \(model.pages.count) pages")
            Text(model.estimate)
            Button("Cancel") { model.exportTask?.cancel() }
          } else if model.verifying {
            Text("Checking original PDF…")
            Button("Cancel") { model.cancelOpen() }
          } else {
            Text(
              model.pages.isEmpty
                ? "Analyzing first page…"
                : "Pages 1–\(model.pages.count) of \(model.totalPages) ready")
            if model.loading {
              Button("Cancel Analysis") { model.cancelAnalysis() }
            } else {
              Button("Resume Analysis") { model.resumeAnalysis() }
            }
          }
          Spacer(minLength: 0)
        }
        .font(.caption)
        .padding(.horizontal, 12)
        .frame(height: exportBarHeight)
        .background { panelMaterial }
        .overlay(alignment: .top) { Divider() }
        .padding(.leading, left).padding(.trailing, right)
        .accessibilityElement(children: .contain)
      }
    }
    .overlay(alignment: .bottomTrailing) {
      if !model.pages.isEmpty && !model.focusMode {
        approvalButton
          .padding(.trailing, right + 14)
          .padding(.bottom, exportBarHeight + 14)
      }
    }
    .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
  }

  var approvalButton: some View {
    let showNumber = model.visibleIndices.count > 1 || model.selectedIndices.count > 1
    let pageName = "Page \(model.selected + 1)"
    let approved = model.isCurrentPageApproved
    let title =
      approved
      ? (showNumber ? "\(pageName) Approved" : "Approved")
      : (showNumber ? "Approve \(pageName)" : "Approve")
    let label = HStack(spacing: 8) {
      Text(title)
      Image(systemName: approved ? "checkmark.circle.fill" : "checkmark.circle")
        .foregroundStyle(approved ? Color.green : Color.primary)
    }
    .font(.callout.weight(.semibold))
    .padding(.horizontal, 16)
    .frame(height: 36)
    .contentShape(Capsule())
    return Button(action: model.togglePageApproval) { label }
      .buttonStyle(.plain)
      .accessibilityLabel(
        approved
          ? "Page \(model.selected + 1) approved, mark needs review"
          : "Approve page \(model.selected + 1)"
      )
      .modifier(GlassCapsule(interactive: true, reduceTransparency: reduceTransparency))
      .fixedSize()
      .help(
        approved
          ? "Mark current page as needing review (⌘Return)" : "Approve current page (⌘Return)")
  }

  var pageStatus: String {
    let indices = model.visibleIndices
    if indices.count == 2 { return "Pages \(indices[0]+1)–\(indices[1]+1) of \(model.totalPages)" }
    return "Page \(model.selected+1) of \(model.totalPages)"
  }

  func pageCanvas(in viewport: CGSize, insets: CanvasInsets) -> some View {
    let indices = model.visibleIndices
    let mode = model.focusMode ? "Restored" : model.previewMode
    let showCrop =
      model.showCropBoundary && !model.focusMode && (mode == "Restored" || mode == "Compare")
    let visiblePreviews = Dictionary(
      uniqueKeysWithValues: indices.compactMap { index -> (Int, PagePreview)? in
        if let preview = model.previews[index] { return (index, preview) }
        guard let thumbnail = model.placeholders[index] else { return nil }
        let settings = model.pages[index].current
        let trimmed = (try? settings.geometry.cropImage(thumbnail)) ?? thumbnail
        return (
          index,
          PagePreview(
            original: thumbnail, rawRestored: thumbnail, preRotationOriginal: thumbnail,
            preRotationRestored: thumbnail,
            alignedOriginal: trimmed, uncroppedOriginal: thumbnail,
            uncroppedRestored: thumbnail, restored: RestorationPreview(image: trimmed, mask: nil),
            settings: settings)
        )
      })

    let fullCrop = CGRect(x: 0, y: 0, width: 1, height: 1)
    let liveAngles: [Int: Double] = Dictionary(
      uniqueKeysWithValues: indices.compactMap { index -> (Int, Double)? in
        guard mode == "Compare" || mode == "Restored",
          let preview = visiblePreviews[index],
          preview.canLiveRotate(to: model.pages[index].current)
        else { return nil }
        let angle = model.pages[index].current.geometry.angle
        guard
          model.straighteningPage == index || preview.settings.geometry.angle != angle
            || (model.previews[index] == nil && angle != 0)
        else { return nil }
        return (index, angle)
      })
    let placements = indices.map { index -> CropPreviewPlacement in
      guard let preview = visiblePreviews[index] else {
        return CropPreviewPlacement(sourceSize: CGSize(width: 1, height: 1), crop: fullCrop)
      }
      let useFull = showCrop || liveAngles[index] != nil
      let image =
        (mode == "Mask" || mode == "Original")
        ? preview.original : (useFull ? preview.uncroppedRestored : preview.restored.image)
      let size = CGSize(width: image.width, height: image.height)
      // Pixel-rounded live crop dimensions match the final rendered page,
      // without waiting for the restoration task on each slider drag.
      let crop =
        useFull
        ? CropPreviewPlacement.normalized(
          pixelCrop: model.pages[index].current.geometry.pixelCrop(
            width: image.width, height: image.height),
          sourceSize: size) : fullCrop
      return CropPreviewPlacement(sourceSize: size, crop: crop)
    }
    let ratios = placements.map(\.retainedRatio)
    let sumRatio = max(0.01, ratios.reduce(0, +))
    let gutter: CGFloat = indices.count == 2 ? 4 : 0
    let fitHeight = CanvasLayout.fittedHeight(
      viewport: viewport, insets: insets, ratio: sumRatio, gutter: gutter)
    let height = fitHeight * model.zoom
    let gap = gutter * model.zoom
    let width = height * sumRatio + gap
    let layout = CanvasLayout(
      viewport: viewport, insets: insets, imageSize: CGSize(width: width, height: height))
    let documentSize = layout.documentSize
    return PanScrollView(layout: layout, zoom: $model.zoom) {
      HStack(spacing: gap) {
        ForEach(indices, id: \.self) { index in
          if let preview = visiblePreviews[index], let offset = indices.firstIndex(of: index) {
            let placement = placements[offset]
            let retained = CGRect(x: 0, y: 0, width: height * ratios[offset], height: height)
            let full = placement.fullFrame(in: retained)
            let visible =
              showCrop
              ? placement.visibleGuideFrame(
                in: retained, clipLeading: offset > 0, clipTrailing: offset < indices.count - 1,
                gap: gap) : retained
            let liveAngle = liveAngles[index]
            let useFull = showCrop || liveAngle != nil
            let preparing = model.previews[index] == nil
            let placeholderImage =
              (mode == "Mask" || mode == "Original" || showCrop)
              ? preview.original : preview.restored.image
            let comparison = Comparison(
              original: liveAngle != nil
                ? preview.preRotationOriginal
                : (preparing
                  ? placeholderImage
                  : (mode == "Compare"
                    ? (useFull ? preview.uncroppedOriginal : preview.alignedOriginal)
                    : preview.original)),
              restored: liveAngle != nil
                ? preview.preRotationRestored
                : (useFull ? preview.uncroppedRestored : preview.restored.image),
              mask: preview.restored.mask,
              mode: preparing ? "Original" : mode, position: $model.compare,
              cropBoundary: useFull ? placement.crop : nil, showCropOverlay: showCrop,
              liveAngle: liveAngle,
              regionTreatment: model.regionTreatment, regions: model.pages[index].current.regions,
              selectedRegionID: index == model.selected ? model.selectedRegionID : nil,
              selectRegion: { model.selectRegion($0, on: index) },
              addRegion: { model.addRegion($0, to: index) }, activate: { model.select(index) })
            // The overlay can extend beyond the cropped page's
            // layout slot without expanding its fit-to-window size.
            Color.clear.frame(width: retained.width, height: retained.height)
              .overlay(alignment: .topLeading) {
                Color.clear.frame(width: visible.width, height: visible.height)
                  .overlay(alignment: .topLeading) {
                    comparison.frame(width: full.width, height: full.height)
                      .offset(x: full.minX - visible.minX, y: full.minY - visible.minY)
                  }
                  .clipped()
                  .contentShape(Rectangle())
                  .offset(x: visible.minX, y: visible.minY)
              }
              .overlay {
                if model.straighteningPage == index && !model.focusMode {
                  StraightenGuides()
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
              }
              .overlay {
                if model.layout.isSpread && indices.count == 2 && index == model.selected
                  && !model.focusMode
                {
                  Rectangle().strokeBorder(Color.accentColor, lineWidth: 2).allowsHitTesting(false)
                }
              }
              .overlay(alignment: .topTrailing) {
                if preparing {
                  ProgressView().controlSize(.small).padding(8)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                    .padding(8)
                    .accessibilityLabel("Preparing page preview")
                    .allowsHitTesting(false)
                }
              }
              .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
              .accessibilityLabel("Page \(index+1)\(index==model.selected ? ", selected" : "")")
          }
        }
      }
      .frame(width: width, height: height)
      .frame(
        width: documentSize.width - insets.left - insets.right,
        height: documentSize.height - insets.top - insets.bottom
      )
      .padding(.leading, insets.left).padding(.trailing, insets.right)
      .padding(.top, insets.top).padding(.bottom, insets.bottom)
    }
    .id(indices)
  }

  var exportOptions: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("Export PDF").font(.headline)
      Form {
        Picker("Longest Edge", selection: $model.exportSize) {
          Text("Source estimate").tag(0)
          Text("2400 px").tag(2400)
          Text("3200 px").tag(3200)
          Text("4800 px").tag(4800)
        }
        Picker("Compression", selection: $model.compression) {
          ForEach(ExportCompression.allCases) { Text($0.rawValue).tag($0) }
        }
        Toggle("Recognize Text for Search", isOn: $model.searchable)
      }
      .formStyle(.columns)
      .fixedSize(horizontal: false, vertical: true)
      HStack {
        Spacer()
        Button("Cancel") { model.showExport = false }
          .keyboardShortcut(.cancelAction)
        Button("Export…", action: model.confirmExportOptions)
          .keyboardShortcut(.defaultAction)
          .disabled(!model.canExport)
      }
    }
    .padding(20)
    .frame(width: 410)
  }
}

extension RegionTreatment {
  var symbolName: String {
    switch self {
    case .photo: return "photo"
    case .drawing: return "pencil.and.outline"
    case .paper: return "doc"
    }
  }

  var tint: Color {
    switch self {
    case .photo: return .blue
    case .drawing: return .orange
    case .paper: return .secondary
    }
  }
}

/// Screen-aligned, contrast-safe guides only while dragging Straighten.
private struct StraightenGuides: View {
  var body: some View {
    Canvas { context, size in
      // Keep the guide spacing useful at fit-to-window and at high zoom.
      let spacing: CGFloat = 64
      let count = max(1, Int(size.height / spacing))
      var lines = Path()
      for i in 1...count {
        let y = size.height * CGFloat(i) / CGFloat(count + 1)
        lines.move(to: CGPoint(x: 0, y: y))
        lines.addLine(to: CGPoint(x: size.width, y: y))
      }
      context.stroke(lines, with: .color(.black.opacity(0.55)), lineWidth: 2)
      context.stroke(lines, with: .color(.white.opacity(0.82)), lineWidth: 0.75)
    }
  }
}

struct Comparison: View {
  let original: CGImage
  let restored: CGImage
  let mask: CGImage?
  let mode: String
  @Binding var position: Double
  let cropBoundary: CGRect?
  let showCropOverlay: Bool
  let liveAngle: Double?
  let regionTreatment: RegionTreatment
  var regionColor: Color { regionTreatment == .paper ? .white : regionTreatment.tint }
  let regions: [ProtectionRegion]
  let selectedRegionID: UUID?
  let selectRegion: (UUID?) -> Void
  let addRegion: (CGRect) -> Void
  let activate: () -> Void
  @GestureState private var draft: CGRect? = nil
  func normalized(_ a: CGPoint, _ b: CGPoint, _ w: CGFloat, _ h: CGFloat) -> CGRect {
    let x0 = min(1, max(0, min(a.x, b.x) / w))
    let x1 = min(1, max(0, max(a.x, b.x) / w))
    let y0 = min(1, max(0, min(a.y, b.y) / h))
    let y1 = min(1, max(0, max(a.y, b.y) / h))
    return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
  }
  private func previewImage(_ image: CGImage, width: CGFloat, height: CGFloat) -> some View {
    ZStack {
      Color.white
      Image(decorative: image, scale: 1)
        .resizable()
        .frame(width: width, height: height)
        .rotationEffect(.degrees(liveAngle ?? 0))
    }
    .frame(width: width, height: height)
    .clipped()
    .transaction { $0.animation = nil }
  }

  var body: some View {
    GeometryReader { g in
      let width = g.size.width
      let height = g.size.height
      let normalizedCrop = cropBoundary ?? CGRect(x: 0, y: 0, width: 1, height: 1)
      let kept = CGRect(
        x: normalizedCrop.minX * width, y: normalizedCrop.minY * height,
        width: normalizedCrop.width * width, height: normalizedCrop.height * height)
      let dividerX = kept.minX + kept.width * position
      ZStack(alignment: .topLeading) {
        previewImage(
          mode == "Original" || mode == "Mask" ? original : restored, width: width, height: height)
        if mode == "Mask" {
          if let mask {
            Image(decorative: mask, scale: 1).resizable().frame(width: width, height: height)
              .allowsHitTesting(false)
          }
          ForEach(regions) { region in
            let isSelected = selectedRegionID == region.id
            Rectangle()
              .strokeBorder(.black.opacity(isSelected ? 0.85 : 0.45), lineWidth: isSelected ? 4 : 2)
              .overlay {
                Rectangle().strokeBorder(
                  isSelected
                    ? .white : (region.treatment == .paper ? .white : region.treatment.tint),
                  style: StrokeStyle(lineWidth: isSelected ? 2 : 1, dash: isSelected ? [] : [4, 3]))
              }
              .frame(width: region.rect.width * width, height: region.rect.height * height)
              .offset(x: region.rect.minX * width, y: region.rect.minY * height)
              .allowsHitTesting(false)
              .zIndex(isSelected ? 1 : 0)
          }
          if let draft {
            Rectangle().strokeBorder(regionColor, style: StrokeStyle(lineWidth: 2, dash: [5, 3]))
              .background((regionColor).opacity(0.14))
              .frame(width: draft.width * width, height: draft.height * height)
              .offset(x: draft.minX * width, y: draft.minY * height)
              .allowsHitTesting(false)
          }
          Rectangle().fill(.clear).contentShape(Rectangle())
            .gesture(
              DragGesture(minimumDistance: 3)
                .updating($draft) { v, state, _ in
                  state = normalized(v.startLocation, v.location, width, height)
                }
                .onEnded { v in
                  let rect = normalized(v.startLocation, v.location, width, height)
                  if rect.width * width >= 4 && rect.height * height >= 4 { addRegion(rect) }
                }
            )
            .accessibilityLabel("Drag to assign \(regionTreatment.rawValue) region")
        }
        if mode == "Compare" {
          previewImage(original, width: width, height: height)
            .mask(alignment: .leading) { Rectangle().frame(width: dividerX) }
          Rectangle().fill(.white).frame(width: 1, height: kept.height).offset(
            x: dividerX, y: kept.minY)
          Capsule().fill(Color(nsColor: .windowBackgroundColor)).frame(width: 32, height: 22)
            .overlay(
              Image(systemName: "arrow.left.and.right").font(.system(size: 11, weight: .medium))
            )
            .shadow(radius: 3).position(x: dividerX, y: kept.midY)
          HStack {
            tag("Original")
            Spacer()
            tag("Restored")
          }.padding(8)
            .frame(width: kept.width).offset(x: kept.minX, y: kept.minY)
          Rectangle().fill(.clear).contentShape(Rectangle())
            .gesture(
              DragGesture(minimumDistance: 0).onChanged { value in
                activate()
                position = min(1, max(0, (value.location.x - kept.minX) / max(1, kept.width)))
              }
            ).accessibilityLabel("Before and after comparison")
        }
        if showCropOverlay {
          let rect = kept
          Path { path in
            path.addRect(CGRect(x: 0, y: 0, width: width, height: height))
            path.addRect(rect)
          }
          .fill(.black.opacity(0.48), style: FillStyle(eoFill: true))
          .allowsHitTesting(false)
          Rectangle()
            .strokeBorder(.black.opacity(0.65), lineWidth: 2)
            .overlay {
              Rectangle().strokeBorder(.white, style: StrokeStyle(lineWidth: 1, dash: [5, 3]))
            }
            .frame(width: rect.width, height: rect.height)
            .offset(x: rect.minX, y: rect.minY)
            .allowsHitTesting(false)
        }
      }.clipped()
        .contentShape(Rectangle())
        .simultaneousGesture(
          SpatialTapGesture().onEnded { value in
            if mode == "Mask" {
              let pt = CGPoint(
                x: value.location.x / max(1, width), y: value.location.y / max(1, height))
              selectRegion(regions.last(where: { $0.rect.contains(pt) })?.id)
            } else {
              activate()
            }
          })
    }
  }
  func tag(_ s: String) -> some View {
    Text(s).font(.system(size: 10, weight: .medium)).padding(.horizontal, 8).padding(.vertical, 4)
      .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 4)).foregroundStyle(
        .white)
  }
}

struct ProjectAutosave: ViewModifier {
  @ObservedObject var model: Studio
  func body(content: Content) -> some View {
    content
      .onChange(of: model.layout) { _, _ in model.scheduleProjectSave() }
      .onChange(of: model.previewMode) { _, _ in model.scheduleProjectSave() }
      .onChange(of: model.selected) { _, _ in model.scheduleProjectSave() }
      .onChange(of: model.compression) { _, _ in model.scheduleProjectSave() }
      .onChange(of: model.exportSize) { _, _ in model.scheduleProjectSave() }
      .onChange(of: model.searchable) { _, _ in model.scheduleProjectSave() }
  }
}
