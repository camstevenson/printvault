import SwiftUI
import SwiftData
import SceneKit
import AppKit
import simd

// MARK: - Camera View Preset

enum CameraViewPreset: String, CaseIterable, Identifiable {
    case isometric = "Iso"
    case front = "Front"
    case top = "Top"
    case side = "Side"

    var id: String { rawValue }
}

// MARK: - Filament Shader Preset

struct FilamentMaterialPreset: Identifiable, Equatable {
    let id: String
    let name: String
    let nsColor: NSColor
    let swatchColor: Color
    let roughness: CGFloat
    let metalness: CGFloat

    static let presets: [FilamentMaterialPreset] = [
        FilamentMaterialPreset(
            id: "bambu-green",
            name: "Bambu Green",
            nsColor: NSColor(calibratedRed: 0.16, green: 0.72, blue: 0.46, alpha: 1.0),
            swatchColor: Color(red: 0.16, green: 0.72, blue: 0.46),
            roughness: 0.35,
            metalness: 0.08
        ),
        FilamentMaterialPreset(
            id: "prusa-orange",
            name: "Prusa Orange",
            nsColor: NSColor(calibratedRed: 0.96, green: 0.44, blue: 0.12, alpha: 1.0),
            swatchColor: Color(red: 0.96, green: 0.44, blue: 0.12),
            roughness: 0.38,
            metalness: 0.05
        ),
        FilamentMaterialPreset(
            id: "matte-slate",
            name: "Matte Slate",
            nsColor: NSColor(calibratedRed: 0.38, green: 0.44, blue: 0.54, alpha: 1.0),
            swatchColor: Color(red: 0.38, green: 0.44, blue: 0.54),
            roughness: 0.62,
            metalness: 0.05
        ),
        FilamentMaterialPreset(
            id: "silk-gold",
            name: "Silk Gold",
            nsColor: NSColor(calibratedRed: 0.92, green: 0.74, blue: 0.24, alpha: 1.0),
            swatchColor: Color(red: 0.92, green: 0.74, blue: 0.24),
            roughness: 0.22,
            metalness: 0.55
        ),
        FilamentMaterialPreset(
            id: "resin-cyan",
            name: "Resin Cyan",
            nsColor: NSColor(calibratedRed: 0.14, green: 0.68, blue: 0.88, alpha: 1.0),
            swatchColor: Color(red: 0.14, green: 0.68, blue: 0.88),
            roughness: 0.25,
            metalness: 0.12
        )
    ]
}

// MARK: - Preview3DView

struct Preview3DView: View {
    @Environment(\.modelContext) private var modelContext
    let item: PrintFileItem
    var onExpand: (() -> Void)? = nil

    @State private var loadedScene: LoadedMeshScene?
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var selectedMaterial: FilamentMaterialPreset = FilamentMaterialPreset.presets[0]
    @State private var showWireframe = false
    @State private var showBuildPlate = true
    @State private var autoRotate = false
    @State private var cameraPreset: CameraViewPreset = .isometric
    @State private var cameraResetToken = 0

    var body: some View {
        ZStack(alignment: .bottom) {
            if let loaded = loadedScene {
                SceneKitViewportRepresentable(
                    meshRootNode: loaded.rootNode,
                    materialPreset: selectedMaterial,
                    showWireframe: showWireframe,
                    showBuildPlate: showBuildPlate,
                    autoRotate: autoRotate,
                    cameraPreset: cameraPreset,
                    cameraResetToken: cameraResetToken
                )
            } else if isLoading {
                VStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.regular)
                    Text("Loading 3D Mesh...")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .underPageBackgroundColor), ignoresSafeAreaEdges: [])
            } else if let errorMessage {
                VStack(spacing: 8) {
                    Image(systemName: "cube.transparent")
                        .font(.system(size: 32))
                        .foregroundStyle(.secondary)
                    Text("Preview Unavailable")
                        .font(.headline)
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .underPageBackgroundColor), ignoresSafeAreaEdges: [])
            }

            // Top overlay badges + camera preset switcher + expand button
            VStack {
                HStack(spacing: 6) {
                    Text(item.format.badgeText)
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(item.format.badgeColor.opacity(0.88))
                        .foregroundStyle(.white)
                        .clipShape(Capsule())

                    if item.hasDimensions {
                        Text(item.formattedDimensions)
                            .font(.caption2.monospacedDigit().weight(.medium))
                            .foregroundStyle(.white.opacity(0.92))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(.ultraThinMaterial, in: Capsule())
                            .overlay(
                                Capsule()
                                    .strokeBorder(.white.opacity(0.14), lineWidth: 0.75)
                            )
                            .environment(\.colorScheme, .dark)
                    }

                    Spacer()

                    Menu {
                        ForEach(CameraViewPreset.allCases) { preset in
                            Button {
                                cameraPreset = preset
                                cameraResetToken += 1
                            } label: {
                                if cameraPreset == preset {
                                    Label(preset.rawValue, systemImage: "checkmark")
                                } else {
                                    Text(preset.rawValue)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "camera.viewfinder")
                            Text(cameraPreset.rawValue)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 8, weight: .bold))
                                .foregroundStyle(.white.opacity(0.75))
                        }
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(
                            Capsule()
                                .strokeBorder(.white.opacity(0.14), lineWidth: 0.75)
                        )
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .environment(\.colorScheme, .dark)
                    .fixedSize()
                    .accessibilityLabel("Camera Angle: \(cameraPreset.rawValue)")
                    .help("Camera Angle Preset")

                    if let onExpand {
                        Button(action: onExpand) {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(width: 24, height: 24)
                                .background(.ultraThinMaterial, in: Circle())
                                .overlay(
                                    Circle()
                                        .strokeBorder(.white.opacity(0.14), lineWidth: 0.75)
                                )
                        }
                        .buttonStyle(.plain)
                        .environment(\.colorScheme, .dark)
                        .accessibilityLabel("Expand 3D Preview")
                        .help("Expand Interactive 3D Preview (Space)")
                    }
                }
                .padding(10)
                Spacer()
            }

            // Bottom floating viewport HUD
            HStack(spacing: 8) {
                // Filament color swatches
                HStack(spacing: 5) {
                    ForEach(FilamentMaterialPreset.presets) { preset in
                        let isSelected = selectedMaterial.id == preset.id
                        Button {
                            selectedMaterial = preset
                        } label: {
                            Circle()
                                .fill(preset.swatchColor)
                                .frame(width: 14, height: 14)
                                .overlay(
                                    Circle()
                                        .strokeBorder(
                                            isSelected ? Color.white : Color.white.opacity(0.25),
                                            lineWidth: isSelected ? 2 : 0.75
                                        )
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Filament Color: \(preset.name)")
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                        .help(preset.name)
                    }
                }

                Divider()
                    .frame(height: 14)

                HStack(spacing: 4) {
                    ViewportHUDIconButton(
                        title: "Toggle Wireframe Mesh",
                        systemImage: "network",
                        isActive: showWireframe
                    ) {
                        showWireframe.toggle()
                    }

                    ViewportHUDIconButton(
                        title: "Toggle Slicer Build Plate Grid",
                        systemImage: "squareshape.split.3x3",
                        isActive: showBuildPlate
                    ) {
                        showBuildPlate.toggle()
                    }

                    ViewportHUDIconButton(
                        title: "Toggle Turntable Auto-Rotation",
                        systemImage: "arrow.triangle.2.circlepath",
                        isActive: autoRotate
                    ) {
                        autoRotate.toggle()
                    }

                    ViewportHUDIconButton(
                        title: "Reset Camera View",
                        systemImage: "scope",
                        isActive: false
                    ) {
                        cameraPreset = .isometric
                        cameraResetToken += 1
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(.white.opacity(0.14), lineWidth: 0.75)
            )
            .environment(\.colorScheme, .dark)
            .padding(.bottom, 10)
        }
        .task(id: item.filePath) {
            await loadItemMesh()
        }
    }

    private func loadItemMesh() async {
        isLoading = true
        errorMessage = nil
        loadedScene = nil

        do {
            let result = try await MeshLoaderService.loadMesh(at: item.fileURL)
            guard !Task.isCancelled else { return }
            loadedScene = result
            // Update SwiftData item metrics if not yet populated (or upgrading legacy records without surface area)
            if !item.meshAnalyzed || item.triangleCount == 0 || item.surfaceAreaCm2 == 0 {
                item.vertexCount = result.metadata.vertexCount
                item.triangleCount = result.metadata.triangleCount
                item.dimensionX = result.metadata.dimensionX
                item.dimensionY = result.metadata.dimensionY
                item.dimensionZ = result.metadata.dimensionZ
                item.estimatedVolumeCm3 = result.metadata.volumeCm3
                item.surfaceAreaCm2 = result.metadata.surfaceAreaCm2 > 0 ? result.metadata.surfaceAreaCm2 : -1
                item.embeddedSubModelCount = result.metadata.subModelCount
                item.meshAnalyzed = true
                try? modelContext.save()
            }
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
        if !Task.isCancelled {
            isLoading = false
        }
    }
}

// MARK: - Circular Floating HUD Icon Button

private struct ViewportHUDIconButton: View {
    let title: String
    let systemImage: String
    let isActive: Bool
    let action: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 11, weight: isActive ? .semibold : .medium))
                .foregroundStyle(isActive ? .white : .white.opacity(isHovering ? 0.95 : 0.78))
                .frame(width: 24, height: 24)
                .background(
                    Circle()
                        .fill(
                            isActive
                                ? Color.accentColor
                                : (isHovering ? Color.white.opacity(0.14) : Color.clear)
                        )
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if isHovering != hovering {
                isHovering = hovering
            }
        }
        .accessibilityLabel(title)
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .help(title)
    }
}

// MARK: - Shared Preview Window State

@MainActor
@Observable
final class PreviewWindowState {
    static let shared = PreviewWindowState()

    var filePath: String?
    var isWindowVisible: Bool = false

    private init() {}
}

// MARK: - Resizable 3D Preview Window

struct ExpandedPreview3DWindow: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismissWindow) private var dismissWindow

    @Bindable var previewState: PreviewWindowState
    @Bindable var slicerService: SlicerService

    @State private var item: PrintFileItem?
    @FocusState private var isWindowFocused: Bool

    var body: some View {
        Group {
            if let item {
                Preview3DView(item: item)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .navigationTitle(item.displayTitle)
                    .navigationSubtitle(subtitleText(for: item))
                    .toolbar {
                        ToolbarItemGroup(placement: .primaryAction) {
                            Button {
                                NSWorkspace.shared.activateFileViewerSelecting([item.fileURL])
                            } label: {
                                Label("Reveal in Finder", systemImage: "folder")
                            }
                            .help("Reveal in Finder")

                            Menu {
                                Section("Send to Specific Slicer") {
                                    ForEach(slicerService.profiles) { profile in
                                        Button {
                                            Task {
                                                _ = await slicerService.sendToSlicer(items: [item], using: profile)
                                            }
                                        } label: {
                                            Label(
                                                slicerService.isInstalled(profile) ? profile.name : "\(profile.name) (Configure Path)",
                                                systemImage: profile.iconSystemName
                                            )
                                        }
                                    }
                                }
                            } label: {
                                Label("Send to \(slicerService.defaultProfile.name)", systemImage: "paperplane.fill")
                            } primaryAction: {
                                Task {
                                    _ = await slicerService.sendToSlicer(items: [item], using: slicerService.defaultProfile)
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .help("Send to \(slicerService.defaultProfile.name)")
                        }
                    }
            } else {
                ContentUnavailableView(
                    "No 3D Model Selected",
                    systemImage: "cube.transparent",
                    description: Text("Select a model in PrintVault to inspect it in 3D.")
                )
                .navigationTitle("3D Preview")
                .navigationSubtitle("")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .focusable()
        .focused($isWindowFocused)
        .focusEffectDisabled()
        .onKeyPress(.space) {
            dismissWindow(id: "preview")
            return .handled
        }
        .onKeyPress(.escape) {
            dismissWindow(id: "preview")
            return .handled
        }
        .onAppear {
            previewState.isWindowVisible = true
            isWindowFocused = true
        }
        .onDisappear {
            previewState.isWindowVisible = false
        }
        .task(id: previewState.filePath) {
            loadItem(for: previewState.filePath)
        }
    }

    private func loadItem(for path: String?) {
        guard let path else {
            item = nil
            return
        }
        let descriptor = FetchDescriptor<PrintFileItem>(
            predicate: #Predicate { $0.filePath == path }
        )
        item = (try? modelContext.fetch(descriptor))?.first
    }

    private func subtitleText(for item: PrintFileItem) -> String {
        var parts: [String] = [item.fileName]
        if item.hasDimensions {
            parts.append(item.formattedDimensions)
        }
        if item.triangleCount > 0 {
            parts.append("\(item.triangleCount.formatted()) triangles")
        }
        if item.estimatedVolumeCm3 > 0 {
            parts.append(
                String(
                    format: "%.1f cm³ (~%.1f g / %@)",
                    item.estimatedVolumeCm3,
                    item.estimatedPLAWeightGrams,
                    item.formattedEstimatedFilamentLength
                )
            )
        }
        return parts.joined(separator: " • ")
    }
}

// MARK: - Custom Slicer-Style Quaternion Arcball / Pan / Zoom SCNView

private final class OrbitPanZoomSCNView: SCNView {
    private var orbitTarget = SIMD3<Float>(0, 0, 0)
    private var orientation = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
    private var distance: Float = 100.0
    private var modelSpan: Float = 50.0

    private var lastDragPoint: NSPoint?

    func configureCamera(for node: SCNNode, preset: CameraViewPreset) {
        let (minB, maxB) = node.boundingBox
        let dx = Float(maxB.x - minB.x)
        let dy = Float(maxB.y - minB.y)
        let dz = Float(maxB.z - minB.z)
        let span = max(max(dx, dy), max(dz, 10.0))
        let midX = Float(minB.x + maxB.x) * 0.5
        let midY = Float(minB.y + maxB.y) * 0.5
        let midZ = Float(minB.z + maxB.z) * 0.5

        modelSpan = span
        orbitTarget = SIMD3<Float>(midX, midY * 0.9, midZ)
        distance = span * 2.15

        switch preset {
        case .isometric:
            orientation = Self.lookAtQuaternion(
                from: SIMD3<Float>(0.8, 0.65, 0.9),
                to: .zero,
                up: SIMD3<Float>(0, 1, 0)
            )
        case .front:
            orientation = Self.lookAtQuaternion(
                from: SIMD3<Float>(0, 0.10, 1.0),
                to: .zero,
                up: SIMD3<Float>(0, 1, 0)
            )
        case .top:
            orientation = Self.lookAtQuaternion(
                from: SIMD3<Float>(0, 1.0, 0),
                to: .zero,
                up: SIMD3<Float>(0, 0, -1)
            )
        case .side:
            orientation = Self.lookAtQuaternion(
                from: SIMD3<Float>(1.0, 0.10, 0),
                to: .zero,
                up: SIMD3<Float>(0, 1, 0)
            )
        }

        applyCameraTransform()
    }

    private static func lookAtQuaternion(
        from eye: SIMD3<Float>,
        to target: SIMD3<Float>,
        up worldUp: SIMD3<Float>
    ) -> simd_quatf {
        let back = simd_normalize(eye - target)
        let right = simd_normalize(simd_cross(worldUp, back))
        let trueUp = simd_cross(back, right)
        return simd_normalize(simd_quatf(simd_float3x3(right, trueUp, back)))
    }

    private func applyCameraTransform() {
        guard let cameraNode = pointOfView else { return }

        let minDist = max(modelSpan * 0.15, 2.0)
        let maxDist = max(modelSpan * 15.0, 200.0)
        distance = min(max(distance, minDist), maxDist)
        orientation = simd_normalize(orientation)

        let camBack = orientation.act(SIMD3<Float>(0, 0, 1))
        let camPos = orbitTarget + camBack * distance

        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        cameraNode.camera?.zNear = Double(max(0.05, distance * 0.005))
        cameraNode.camera?.zFar = Double(max(modelSpan * 30.0, distance * 12.0))
        cameraNode.simdPosition = camPos
        cameraNode.simdOrientation = orientation
        SCNTransaction.commit()
    }

    // MARK: Left-Click Drag -> Free 360° Arcball Rotation

    override func mouseDown(with event: NSEvent) {
        lastDragPoint = convert(event.locationInWindow, from: nil)
    }

    override func mouseDragged(with event: NSEvent) {
        let current = convert(event.locationInWindow, from: nil)
        guard let prev = lastDragPoint else {
            lastDragPoint = current
            return
        }
        let dx = Float(current.x - prev.x)
        let dy = Float(current.y - prev.y)
        lastDragPoint = current

        if event.modifierFlags.contains(.option) {
            panModel(dx: dx, dy: dy)
        } else {
            rotateArcball(dx: dx, dy: dy)
        }
    }

    override func mouseUp(with event: NSEvent) {
        lastDragPoint = nil
    }

    private func rotateArcball(dx: Float, dy: Float) {
        let dragLen = hypot(dx, dy)
        guard dragLen > 0.0001 else { return }

        let camRight = orientation.act(SIMD3<Float>(1, 0, 0))
        let camUp = orientation.act(SIMD3<Float>(0, 1, 0))
        let camBack = orientation.act(SIMD3<Float>(0, 0, 1))

        // Roll the camera opposite to the screen drag vector so the model rotates directly under the cursor from any angle
        let dragWorld = camRight * dx + camUp * dy
        let rotAxis = simd_cross(dragWorld, camBack)
        let axisLen = simd_length(rotAxis)
        guard axisLen > 1e-6 else { return }

        let refDim = max(min(Float(bounds.width), Float(bounds.height)), 200.0)
        let angle = (dragLen / refDim) * Float.pi * 1.15
        let deltaQ = simd_quatf(angle: angle, axis: rotAxis / axisLen)
        orientation = simd_normalize(deltaQ * orientation)
        applyCameraTransform()
    }

    // MARK: Right-Click Drag (or Middle-Click Drag) -> Pan / Move Model

    private func beginPan(with event: NSEvent) {
        lastDragPoint = convert(event.locationInWindow, from: nil)
    }

    private func continuePan(with event: NSEvent) {
        let current = convert(event.locationInWindow, from: nil)
        guard let prev = lastDragPoint else {
            lastDragPoint = current
            return
        }
        let dx = Float(current.x - prev.x)
        let dy = Float(current.y - prev.y)
        lastDragPoint = current
        panModel(dx: dx, dy: dy)
    }

    private func endPan() {
        lastDragPoint = nil
    }

    override func rightMouseDown(with event: NSEvent) { beginPan(with: event) }
    override func rightMouseDragged(with event: NSEvent) { continuePan(with: event) }
    override func rightMouseUp(with event: NSEvent) { endPan() }

    override func otherMouseDown(with event: NSEvent) { beginPan(with: event) }
    override func otherMouseDragged(with event: NSEvent) { continuePan(with: event) }
    override func otherMouseUp(with event: NSEvent) { endPan() }

    private func panModel(dx: Float, dy: Float) {
        guard let cameraNode = pointOfView else { return }

        let fovDeg = Float(cameraNode.camera?.fieldOfView ?? 40.0)
        let fovRad = fovDeg * .pi / 180.0
        let viewHeight = max(Float(bounds.height), 1.0)
        let worldHeightAtTarget = 2.0 * distance * tan(fovRad * 0.5)
        let unitsPerPoint = worldHeightAtTarget / viewHeight

        let right = orientation.act(SIMD3<Float>(1, 0, 0))
        let up = orientation.act(SIMD3<Float>(0, 1, 0))

        orbitTarget -= right * (dx * unitsPerPoint)
        orbitTarget -= up * (dy * unitsPerPoint)
        applyCameraTransform()
    }

    // MARK: Scroll Wheel & Pinch -> Zoom In / Out

    override func scrollWheel(with event: NSEvent) {
        let rawDelta = Float(event.scrollingDeltaY)
        guard abs(rawDelta) > 0.0001 else { return }

        let scaleFactor: Float = event.hasPreciseScrollingDeltas ? 0.008 : 0.08
        let zoomDelta = rawDelta * scaleFactor
        distance *= exp(-zoomDelta)
        applyCameraTransform()
    }

    override func magnify(with event: NSEvent) {
        let mag = Float(event.magnification)
        let factor = max(0.5, min(2.0, 1.0 + mag))
        distance /= factor
        applyCameraTransform()
    }
}

// MARK: - SceneKit NSViewRepresentable

private struct SceneKitViewportRepresentable: NSViewRepresentable {
    let meshRootNode: SCNNode
    let materialPreset: FilamentMaterialPreset
    let showWireframe: Bool
    let showBuildPlate: Bool
    let autoRotate: Bool
    let cameraPreset: CameraViewPreset
    let cameraResetToken: Int

    final class Coordinator {
        var currentMeshClone: SCNNode?
        var buildPlateNode: SCNNode?
        var cameraNode: SCNNode?
        var lastResetToken: Int = -1
        var lastMaterialId: String?
        var lastAutoRotate: Bool = false
        var lastShowBuildPlate: Bool?
        var lastShowWireframe: Bool?
        var currentSourceNode: SCNNode?
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> OrbitPanZoomSCNView {
        let scnView = OrbitPanZoomSCNView()
        scnView.allowsCameraControl = false
        scnView.autoenablesDefaultLighting = false
        scnView.antialiasingMode = .multisampling4X
        scnView.backgroundColor = NSColor(calibratedRed: 0.11, green: 0.12, blue: 0.15, alpha: 1.0)

        let scene = SCNScene()
        scnView.scene = scene

        // Balanced 3-point studio lighting for crisp 3D depth without overexposure
        MeshLoaderService.addStudioLighting(to: scene)

        let cameraNode = SCNNode()
        let camera = SCNCamera()
        camera.fieldOfView = 40
        cameraNode.camera = camera
        scene.rootNode.addChildNode(cameraNode)
        scnView.pointOfView = cameraNode
        context.coordinator.cameraNode = cameraNode

        return scnView
    }

    func updateNSView(_ scnView: OrbitPanZoomSCNView, context: Context) {
        guard let scene = scnView.scene else { return }

        var meshReplaced = false
        if context.coordinator.currentSourceNode !== meshRootNode {
            context.coordinator.currentMeshClone?.removeFromParentNode()
            context.coordinator.buildPlateNode?.removeFromParentNode()

            let clone = MeshLoaderService.cloneWithIndependentGeometry(meshRootNode)
            scene.rootNode.addChildNode(clone)
            context.coordinator.currentMeshClone = clone
            context.coordinator.currentSourceNode = meshRootNode
            context.coordinator.lastMaterialId = nil
            meshReplaced = true

            // Create build plate grid sized to model (standard 180-250mm+ plate feel)
            let (minB, maxB) = clone.boundingBox
            let spanX = Float(maxB.x - minB.x)
            let spanZ = Float(maxB.z - minB.z)
            let plateSize = max(120.0, max(spanX, spanZ) * 1.6)
            let plate = makeBuildPlateNode(size: CGFloat(plateSize))
            scene.rootNode.addChildNode(plate)
            context.coordinator.buildPlateNode = plate

            scnView.configureCamera(for: clone, preset: cameraPreset)
            context.coordinator.lastResetToken = cameraResetToken
        }

        if !meshReplaced && context.coordinator.lastResetToken != cameraResetToken,
           let clone = context.coordinator.currentMeshClone {
            scnView.configureCamera(for: clone, preset: cameraPreset)
            context.coordinator.lastResetToken = cameraResetToken
        }

        if let clone = context.coordinator.currentMeshClone {
            // Only allocate/assign material when preset actually changed or mesh was replaced
            if context.coordinator.lastMaterialId != materialPreset.id {
                applyMaterial(preset: materialPreset, to: clone)
                context.coordinator.lastMaterialId = materialPreset.id
            }

            if meshReplaced || context.coordinator.lastAutoRotate != autoRotate {
                clone.removeAction(forKey: "turntable")
                if autoRotate {
                    let spin = SCNAction.repeatForever(
                        SCNAction.rotateBy(x: 0, y: CGFloat.pi * 2, z: 0, duration: 12.0)
                    )
                    clone.runAction(spin, forKey: "turntable")
                }
                context.coordinator.lastAutoRotate = autoRotate
            }
        }

        if meshReplaced || context.coordinator.lastShowBuildPlate != showBuildPlate {
            context.coordinator.buildPlateNode?.isHidden = !showBuildPlate
            context.coordinator.lastShowBuildPlate = showBuildPlate
        }
        if context.coordinator.lastShowWireframe != showWireframe {
            scnView.debugOptions = showWireframe ? [.showWireframe] : []
            context.coordinator.lastShowWireframe = showWireframe
        }
    }

    private func applyMaterial(preset: FilamentMaterialPreset, to node: SCNNode) {
        if let geo = node.geometry {
            let mat = SCNMaterial()
            mat.lightingModel = .physicallyBased
            mat.diffuse.contents = preset.nsColor
            mat.roughness.contents = preset.roughness
            mat.metalness.contents = preset.metalness
            mat.isDoubleSided = true
            geo.materials = [mat]
        }
        for child in node.childNodes {
            applyMaterial(preset: preset, to: child)
        }
    }

    private func makeBuildPlateNode(size: CGFloat) -> SCNNode {
        let container = SCNNode()
        let half = Float(size / 2.0)
        let step: Float = size > 260 ? 20.0 : 10.0

        var lineVerts: [SCNVector3] = []
        var indices: [Int32] = []

        var current = -half
        while current <= half + 0.01 {
            let idx = Int32(lineVerts.count)
            lineVerts.append(SCNVector3(CGFloat(current), -0.05, CGFloat(-half)))
            lineVerts.append(SCNVector3(CGFloat(current), -0.05, CGFloat(half)))
            indices.append(idx)
            indices.append(idx + 1)

            let idx2 = Int32(lineVerts.count)
            lineVerts.append(SCNVector3(CGFloat(-half), -0.05, CGFloat(current)))
            lineVerts.append(SCNVector3(CGFloat(half), -0.05, CGFloat(current)))
            indices.append(idx2)
            indices.append(idx2 + 1)

            current += step
        }

        let src = SCNGeometrySource(vertices: lineVerts)
        let data = indices.withUnsafeBufferPointer { Data(buffer: $0) }
        let elem = SCNGeometryElement(
            data: data,
            primitiveType: .line,
            primitiveCount: indices.count / 2,
            bytesPerIndex: MemoryLayout<Int32>.size
        )
        let gridGeo = SCNGeometry(sources: [src], elements: [elem])
        let gridMat = SCNMaterial()
        gridMat.lightingModel = .constant
        gridMat.diffuse.contents = NSColor(calibratedWhite: 0.35, alpha: 0.55)
        gridGeo.firstMaterial = gridMat

        let gridNode = SCNNode(geometry: gridGeo)
        container.addChildNode(gridNode)

        // Subtle X (red) and Y (green) origin axis bars on the build plate
        let axisLen = CGFloat(min(size * 0.25, 30.0))
        let xAxis = SCNNode(geometry: SCNBox(width: axisLen, height: 0.4, length: 0.4, chamferRadius: 0))
        xAxis.geometry?.firstMaterial?.lightingModel = .constant
        xAxis.geometry?.firstMaterial?.diffuse.contents = NSColor.systemRed.withAlphaComponent(0.75)
        xAxis.position = SCNVector3(axisLen / 2, -0.02, 0)
        container.addChildNode(xAxis)

        let yAxis = SCNNode(geometry: SCNBox(width: 0.4, height: 0.4, length: axisLen, chamferRadius: 0))
        yAxis.geometry?.firstMaterial?.lightingModel = .constant
        yAxis.geometry?.firstMaterial?.diffuse.contents = NSColor.systemGreen.withAlphaComponent(0.75)
        yAxis.position = SCNVector3(0, -0.02, -axisLen / 2)
        container.addChildNode(yAxis)

        return container
    }
}
