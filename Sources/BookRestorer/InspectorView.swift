import AppKit
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

extension StudioView {
  var inspector: some View {
    ScrollViewReader { scroll in
      ScrollView {
        VStack(alignment: .leading, spacing: 14) {
          inspectorSection("Presets") {
            NativePresetDropdown(model: model)
              .frame(maxWidth: .infinity)
              .frame(height: 24)
          }
          inspectorSection("Paper") {
            control("White Balance", \.balance)
            control("Whiteness", \.paper)
            control("Illumination", \.illumination)
            control("Binding Shadow", \.bindingShadow)
            control("Texture Removal", \.texture)
            control("Ink Density", \.ink)
            control("Dust & Specks", \.specks)
            control("Bleed-through", \.bleedThrough)
          }
          inspectorSection("Geometry") {
            control(
              "Straighten", \.geometry.angle, range: -5...5, format: { String(format: "%.1f°", $0) }
            )
            control(
              "Left Page Bend", \.geometry.bendLeft, range: -0.04...0.04,
              format: { String(format: "%.1f%%", $0 * 100) })
            control(
              "Right Page Bend", \.geometry.bendRight, range: -0.04...0.04,
              format: { String(format: "%.1f%%", $0 * 100) })
            if model.previewMode == "Original" || model.previewMode == "Mask" {
              Button("Preview Geometry") { model.previewMode = "Restored" }
            }
            HStack {
              Button("Auto Straighten", action: model.autoDeskew)
                .disabled(model.previews[model.selected] == nil)
              Spacer()
              Button("Reset Alignment", action: model.resetAlignment)
                .disabled(model.adjustment.geometry.withoutCrop.isIdentity)
            }
          }
          inspectorSection("Crop") {
            control(
              "Top", \.geometry.top, range: 0...0.30, format: { String(format: "%.1f%%", $0 * 100) }
            )
            control(
              "Bottom", \.geometry.bottom, range: 0...0.30,
              format: { String(format: "%.1f%%", $0 * 100) })
            control(
              "Left", \.geometry.left, range: 0...0.30,
              format: { String(format: "%.1f%%", $0 * 100) })
            control(
              "Right", \.geometry.right, range: 0...0.30,
              format: { String(format: "%.1f%%", $0 * 100) })
            HStack(spacing: 6) {
              Button("Auto Crop", action: model.autoCrop)
                .disabled(model.previews[model.selected] == nil)
              Spacer(minLength: 0)
              Toggle(
                isOn: Binding(
                  get: { model.showCropBoundary },
                  set: { value in
                    if value { model.showCropGuide() } else { model.showCropBoundary = false }
                  })
              ) {
                Image(systemName: model.showCropBoundary ? "eye" : "eye.slash")
                  .accessibilityHidden(true)
              }
              .toggleStyle(.button)
              .accessibilityLabel("Preview Crop Boundary")
              .help(model.showCropBoundary ? "Hide Crop Boundary" : "Preview Crop Boundary")
              Button("Reset Crop", action: model.resetCrop)
                .disabled(!model.adjustment.geometry.hasCrop)
            }
          }
          inspectorSection("Image") {
            control("Contrast", \.contrast)
            control("Saturation", \.saturation, range: -0.5...0.5)
            control("Descreen", \.descreen)
            control("Protect Photos", \.protect)
            control("Protect Sketches", \.protectDrawings)
          }
          inspectorSection("Photographs") {
            control(
              "Exposure", \.photoExposure, range: -1...1, format: { String(format: "%+.2f", $0) })
            control("Photo Contrast", \.photoContrast, range: -0.5...0.5)
            control("Warmth", \.photoWarmth, range: -1...1)
            control("Photo Saturation", \.photoSaturation, range: -0.5...0.5)
            control("Sharpen", \.photoSharpness)
          }
          inspectorSection("Content Regions") {
            if model.previewMode == "Mask" {
              RegionToolSelector(selection: $model.regionTreatment)
                .frame(maxWidth: .infinity)
              Text(
                "Blue regions protect photos; amber regions protect sketches. Choose a tool and drag on the page. Use Paper to remove protection."
              )
              .foregroundStyle(.secondary)
              .fixedSize(horizontal: false, vertical: true)
              manualRegions
              Button(action: model.finishMaskEditing) {
                Label("Done Editing Regions", systemImage: "checkmark")
                  .labelStyle(.titleAndIcon)
                  .frame(maxWidth: .infinity, minHeight: 24, alignment: .center)
              }
              .buttonStyle(.bordered)
            } else {
              Button {
                model.previewMode = "Mask"
              } label: {
                Label("Edit Regions", systemImage: "square.dashed")
                  .labelStyle(.titleAndIcon)
                  .frame(maxWidth: .infinity, minHeight: 24, alignment: .center)
                  .contentShape(Rectangle())
              }
              .buttonStyle(.bordered)
              .controlSize(.regular)
              .help("Choose which areas to protect or clean")
            }
          }
          .id("mask-controls")
        }
        .padding(12)
      }
      .onChange(of: model.previewMode) { _, mode in
        if mode == "Mask" {
          // Wait for the expanded editing section to participate in layout.
          DispatchQueue.main.async {
            guard model.previewMode == "Mask" else { return }
            scroll.scrollTo("mask-controls", anchor: .top)
          }
        }
      }
    }
    .modifier(PanelScrollChrome())
    .font(.system(size: 12))
    .disabled(model.pages.isEmpty)
  }

  var manualRegions: some View {
    VStack(alignment: .leading, spacing: 5) {
      Text("Manual Regions")
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(.secondary)
      if model.adjustment.regions.isEmpty {
        Text("No manual regions")
          .foregroundStyle(.secondary)
          .padding(.vertical, 4)
      } else {
        VStack(spacing: 1) {
          ForEach(Array(model.adjustment.regions.enumerated()), id: \.element.id) {
            offset, region in
            let selected = model.selectedRegionID == region.id
            Button {
              model.selectRegion(region.id, on: model.selected)
            } label: {
              HStack(spacing: 7) {
                Image(systemName: region.treatment.symbolName)
                  .foregroundStyle(selected ? Color.white : region.treatment.tint)
                  .frame(width: 16)
                Text("\(region.treatment.rawValue) \(offset+1)")
                Spacer()
                if selected {
                  Image(systemName: "checkmark").font(.system(size: 10, weight: .medium))
                }
              }
              .foregroundStyle(selected ? Color.white : Color.primary)
              .padding(.horizontal, 7)
              .frame(height: 24)
              .frame(maxWidth: .infinity, alignment: .leading)
              .background(
                selected ? Color(nsColor: .selectedContentBackgroundColor) : Color.clear,
                in: RoundedRectangle(cornerRadius: 4)
              )
              .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected ? [.isSelected] : [])
            .contextMenu {
              Button("Delete Region", role: .destructive) { model.deleteRegion(region.id) }
            }
          }
        }
        HStack {
          Button {
            model.deleteSelectedRegion()
          } label: {
            Label("Delete", systemImage: "minus")
          }
          .disabled(model.selectedRegion == nil)
          .help("Delete selected region (Delete)")
          Spacer()
          Button("Clear All", action: model.clearRegions)
        }
        .padding(.top, 2)
      }
    }
  }

  func inspectorSection<Content: View>(_ name: String, @ViewBuilder content: () -> Content)
    -> some View
  {
    VStack(alignment: .leading, spacing: 6) {
      Text(name)
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(.secondary)
        .accessibilityAddTraits(.isHeader)
        .padding(.horizontal, 10)
      VStack(alignment: .leading, spacing: 8) {
        content()
      }
      .padding(10)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
          .fill(
            reduceTransparency
              ? Color(nsColor: .controlBackgroundColor) : Color.primary.opacity(0.055))
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }

  func control(
    _ label: String, _ path: WritableKeyPath<Adjustments, Double>,
    range: ClosedRange<Double> = 0...1,
    format: (Double) -> String = { String(Int(($0 * 100).rounded())) }
  ) -> some View {
    // Every inspector group uses the same columns, regardless of the
    // adjustment's numeric format (integer, signed decimal, degrees, %).
    HStack(spacing: 8) {
      HStack(spacing: 8) {
        Text(label).foregroundStyle(
          model.adjustment[keyPath: path] == model.recommended[keyPath: path]
            ? Color.primary : Color.accentColor
        )
        .frame(width: 112, alignment: .leading)
        .lineLimit(1)
        Text(format(model.adjustment[keyPath: path]))
          .monospacedDigit()
          .foregroundStyle(.secondary)
          .frame(width: 44, alignment: .trailing)
      }
      .contentShape(Rectangle())
      .onTapGesture(count: 2) { model.resetProperty(path, name: label) }
      .contextMenu {
        Button("Reset to Recommended (" + format(model.recommended[keyPath: path]) + ")") {
          model.resetProperty(path, name: label)
        }
        .disabled(model.adjustment[keyPath: path] == model.recommended[keyPath: path])
      }
      .accessibilityAction(named: Text("Reset to Recommended")) {
        model.resetProperty(path, name: label)
      }
      .help("Double-click to reset " + label + " to " + format(model.recommended[keyPath: path]))
      NativeAdjustmentSlider(
        value: Binding(
          get: { model.adjustment[keyPath: path] },
          set: { model.updateSlider(path, value: $0, name: label) }),
        range: range, label: label,
        onBegin: { model.beginSlider(label, path: path) }, onEnd: { model.finishSlider() }
      )
      .frame(minWidth: 72, maxWidth: .infinity)
      .frame(height: 19)
    }
    .frame(height: 22)
  }

}
