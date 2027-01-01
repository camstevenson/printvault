import Foundation
import AppKit
import SwiftUI
import Testing
import SwiftData
import SceneKit
import simd
@testable import PrintVault

@Suite("PrintVault Core Tests")
struct PrintVaultTests {

    private func makeTempDir() throws -> URL {
        let dir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("PrintVaultTests_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: - Binary STL Generation & Parsing

    @Test("Binary STL sample cube generates valid bytes and parses exact 20mm dimensions and 8cm3 volume")
    func binarySTLGenerationAndParsing() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let cubeURL = dir.appendingPathComponent("Calibration_XYZ_20mm_Cube.stl")
        let tris = SampleMeshGenerator.makeBoxTriangles(
            min: SIMD3<Float>(-10, -10, 0),
            max: SIMD3<Float>(10, 10, 20)
        )
        #expect(tris.count == 12)

        let written = SampleMeshGenerator.writeBinarySTL(
            triangles: tris,
            headerText: "Unit Test Cube",
            to: cubeURL
        )
        #expect(written == true)

        let rawData = try Data(contentsOf: cubeURL)
        // Binary STL specification: 80-byte header + 4-byte uint32 count + 50 bytes per triangle
        #expect(rawData.count == 84 + 12 * 50)

        let loaded = try await MeshLoaderService.loadMesh(at: cubeURL)
        #expect(loaded.metadata.triangleCount == 12)
        #expect(abs(loaded.metadata.dimensionX - 20.0) < 0.01)
        #expect(abs(loaded.metadata.dimensionY - 20.0) < 0.01)
        #expect(abs(loaded.metadata.dimensionZ - 20.0) < 0.01)
        #expect(abs(loaded.metadata.volumeCm3 - 8.0) < 0.05)
        #expect(abs(loaded.metadata.surfaceAreaCm2 - 24.0) < 0.05)
    }

    @Test("Per-component volume sums disconnected shells even when one shell has inverted triangle winding")
    func perComponentInvertedWindingVolume() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let cubeA = SampleMeshGenerator.makeBoxTriangles(
            min: SIMD3<Float>(0, 0, 0),
            max: SIMD3<Float>(20, 20, 20)
        )
        // Second disconnected cube with inverted winding (simulating a mirrored sub-part)
        let cubeBInverted = SampleMeshGenerator.makeBoxTriangles(
            min: SIMD3<Float>(50, 0, 0),
            max: SIMD3<Float>(70, 20, 20)
        ).map { ($0.0, $0.2, $0.1) }

        let url = dir.appendingPathComponent("two_cubes_one_mirrored.stl")
        #expect(SampleMeshGenerator.writeBinarySTL(triangles: cubeA + cubeBInverted, headerText: "Mirrored Sub-Part", to: url))

        let loaded = try await MeshLoaderService.loadMesh(at: url)
        #expect(abs(loaded.metadata.volumeCm3 - 16.0) < 0.05)
        #expect(abs(loaded.metadata.surfaceAreaCm2 - 48.0) < 0.05)
    }

    // MARK: - ASCII STL Parsing

    @Test("ASCII STL parses triangles and bounding box dimensions")
    func asciiSTLParsing() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let asciiSTL = """
        solid unit_tetra
          facet normal 0 0 -1
            outer loop
              vertex 0 0 0
              vertex 10 0 0
              vertex 0 10 0
            endloop
          endfacet
          facet normal 0 -1 0
            outer loop
              vertex 0 0 0
              vertex 0 0 15
              vertex 10 0 0
            endloop
          endfacet
        endsolid unit_tetra
        """
        let url = dir.appendingPathComponent("ascii_test.stl")
        try asciiSTL.write(to: url, atomically: true, encoding: .utf8)

        let loaded = try await MeshLoaderService.loadMesh(at: url)
        #expect(loaded.metadata.triangleCount == 2)
        #expect(abs(loaded.metadata.dimensionX - 10.0) < 0.01)
        #expect(abs(loaded.metadata.dimensionY - 10.0) < 0.01)
        #expect(abs(loaded.metadata.dimensionZ - 15.0) < 0.01)
    }

    // MARK: - 3MF Generation, Units, and Transform Parsing

    @Test("Sample 3MF archive parses valid hexagonal geometry")
    func sample3MFParsing() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let url = dir.appendingPathComponent("Hexagonal_Desk_Organizer.3mf")
        let created = SampleMeshGenerator.createSample3MFFile(at: url)
        #expect(created == true)

        let loaded = try await MeshLoaderService.loadMesh(at: url)
        #expect(loaded.metadata.triangleCount == 24)
        #expect(abs(loaded.metadata.dimensionZ - 48.0) < 0.1)
        #expect(loaded.metadata.dimensionX > 40.0)
        #expect(loaded.metadata.dimensionY > 40.0)
    }

    @Test("3MF parser converts inch units to mm and applies build item transforms")
    func threeMFUnitAndTransformParsing() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let staging = dir.appendingPathComponent("stage", isDirectory: true)
        let modelDir = staging.appendingPathComponent("3D", isDirectory: true)
        try FileManager.default.createDirectory(at: modelDir, withIntermediateDirectories: true)

        // 1x1x1 inch cube placed twice via build transforms: one at origin, one shifted +2 inches in X -> total X span = 3 inches = 76.2 mm
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <model unit="inch" xmlns="http://schemas.microsoft.com/3dmanufacturing/core/2015/02">
          <resources>
            <object id="1" type="model">
              <mesh>
                <vertices>
                  <vertex x="0" y="0" z="0" />
                  <vertex x="1" y="0" z="0" />
                  <vertex x="1" y="1" z="0" />
                  <vertex x="0" y="1" z="0" />
                  <vertex x="0" y="0" z="1" />
                  <vertex x="1" y="0" z="1" />
                  <vertex x="1" y="1" z="1" />
                  <vertex x="0" y="1" z="1" />
                </vertices>
                <triangles>
                  <triangle v1="0" v2="2" v3="1" />
                  <triangle v1="0" v2="3" v3="2" />
                  <triangle v1="4" v2="5" v3="6" />
                  <triangle v1="4" v2="6" v3="7" />
                </triangles>
              </mesh>
            </object>
          </resources>
          <build>
            <item objectid="1" transform="1 0 0 0 1 0 0 0 1 0 0 0" />
            <item objectid="1" transform="1 0 0 0 1 0 0 0 1 2 0 0" />
          </build>
        </model>
        """
        try xml.write(to: modelDir.appendingPathComponent("3dmodel.model"), atomically: true, encoding: .utf8)

        let archiveURL = dir.appendingPathComponent("transformed_plate.3mf")
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        proc.currentDirectoryURL = staging
        proc.arguments = ["-q", "-r", archiveURL.path, "3D"]
        try proc.run()
        proc.waitUntilExit()
        #expect(proc.terminationStatus == 0)

        let loaded = try await MeshLoaderService.loadMesh(at: archiveURL)
        #expect(loaded.metadata.subModelCount == 2)
        #expect(loaded.metadata.triangleCount == 8)
        #expect(abs(loaded.metadata.dimensionX - 76.2) < 0.1)
        #expect(abs(loaded.metadata.dimensionY - 25.4) < 0.1)
        #expect(abs(loaded.metadata.dimensionZ - 25.4) < 0.1)
    }

    @Test("High-poly 600k-triangle 3MF parses quickly with exact metadata and watertight preview LOD")
    func highPoly3MFFastByteParserAndLOD() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let staging = dir.appendingPathComponent("stage_highpoly", isDirectory: true)
        let objectsDir = staging.appendingPathComponent("3D/Objects", isDirectory: true)
        try FileManager.default.createDirectory(at: objectsDir, withIntermediateDirectories: true)

        // Generate a 550x550 grid (~605,000 triangles) inside an external 3D/Objects/grid.model referenced via <component p:path>
        let n = 550
        var subXML = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<model unit=\"millimeter\" xmlns=\"http://schemas.microsoft.com/3dmanufacturing/core/2015/02\"><resources><object id=\"2\" type=\"model\"><mesh><vertices>\n"
        subXML.reserveCapacity(42_000_000)
        for y in 0...n {
            let fy = Double(y) * (50.0 / Double(n))
            for x in 0...n {
                let fx = Double(x) * (50.0 / Double(n))
                let fz = sin(fx * 0.2) * cos(fy * 0.2) * 5.0 + 5.0
                subXML += "<vertex x=\"\(String(format: "%.3f", fx))\" y=\"\(String(format: "%.3f", fy))\" z=\"\(String(format: "%.3f", fz))\"/>\n"
            }
        }
        subXML += "</vertices><triangles>\n"
        let stride = n + 1
        for y in 0..<n {
            for x in 0..<n {
                let i0 = y * stride + x
                let i1 = i0 + 1
                let i2 = i0 + stride
                let i3 = i2 + 1
                subXML += "<triangle v1=\"\(i0)\" v2=\"\(i1)\" v3=\"\(i3)\"/>\n"
                subXML += "<triangle v1=\"\(i0)\" v2=\"\(i3)\" v3=\"\(i2)\"/>\n"
            }
        }
        subXML += "</triangles></mesh></object></resources></model>"
        try subXML.write(to: objectsDir.appendingPathComponent("grid.model"), atomically: true, encoding: .utf8)

        let rootXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <model unit="millimeter" xmlns="http://schemas.microsoft.com/3dmanufacturing/core/2015/02" xmlns:p="http://schemas.microsoft.com/3dmanufacturing/production/2015/06">
          <resources>
            <object id="1" type="model">
              <components>
                <component p:path="/3D/Objects/grid.model" objectid="2" transform="1 0 0 0 1 0 0 0 1 0 0 0" />
              </components>
            </object>
          </resources>
          <build>
            <item objectid="1" transform="1 0 0 0 1 0 0 0 1 0 0 0" />
            <item objectid="1" transform="1 0 0 0 1 0 0 0 1 100 0 0" />
          </build>
        </model>
        """
        try rootXML.write(to: staging.appendingPathComponent("3D/3dmodel.model"), atomically: true, encoding: .utf8)

        let archiveURL = dir.appendingPathComponent("highpoly_test.3mf")
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        proc.currentDirectoryURL = staging
        proc.arguments = ["-q", "-1", "-r", archiveURL.path, "3D"]
        try proc.run()
        proc.waitUntilExit()
        #expect(proc.terminationStatus == 0)

        let start = CFAbsoluteTimeGetCurrent()
        let loaded = try await MeshLoaderService.loadMesh(at: archiveURL)
        let elapsed = CFAbsoluteTimeGetCurrent() - start

        // Two transformed instances of the 50mm grid (at X=0 and X=100) -> 1,210,000 triangles and 150mm X span!
        #expect(loaded.metadata.subModelCount == 2)
        #expect(loaded.metadata.triangleCount == n * n * 2 * 2)
        #expect(abs(loaded.metadata.dimensionX - 150.0) < 0.1)
        #expect(abs(loaded.metadata.dimensionY - 50.0) < 0.1)
        #expect(elapsed < 10.0)

        // Preview geometry should preserve the full 150mm bounding span across both separated instances
        let (pMin, pMax) = loaded.rootNode.boundingBox
        #expect(abs(Double(pMax.x - pMin.x) - 150.0) < 1.5)
        let previewTris = loaded.rootNode.childNodes.first?.geometry?.elements.first?.primitiveCount ?? 0
        #expect(previewTris > 1000)
        #expect(previewTris < loaded.metadata.triangleCount)
    }

    // MARK: - File Scanner & Auto-Categorization

    @Test("Folder scanning finds 3D models, skips ignored dirs, and matches folder boundaries safely")
    @MainActor
    func folderScanningAndBoundaryMatching() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let created = SampleMeshGenerator.createSampleModelsOnDisk(in: dir)
        #expect(created.count == 5)

        // Create unsupported .obj and .ply files plus an ignored node_modules directory with a dummy .stl
        try Data("v 0 0 0\nv 1 0 0\nv 0 1 0\nf 1 2 3\n".utf8).write(to: dir.appendingPathComponent("should_ignore.obj"))
        try Data("ply\nformat ascii 1.0\nend_header\n".utf8).write(to: dir.appendingPathComponent("should_ignore.ply"))
        let ignoredDir = dir.appendingPathComponent("node_modules", isDirectory: true)
        try FileManager.default.createDirectory(at: ignoredDir, withIntermediateDirectories: true)
        try Data("dummy".utf8).write(to: ignoredDir.appendingPathComponent("ignored.stl"))

        let found = FileScannerService.enumerateFolderRecursively(at: dir, source: .watchedFolder)
        #expect(found.count == 5)
        #expect(found.allSatisfy { !$0.filePath.contains("/node_modules/") })
        #expect(found.allSatisfy { $0.fileExtension == "stl" || $0.fileExtension == "3mf" })

        // Boundary matching prevents /Downloads matching /Downloads2
        #expect(FileScannerService.matchesFolder("/Users/test/Downloads/part.stl", folderPath: "/Users/test/Downloads") == true)
        #expect(FileScannerService.matchesFolder("/Users/test/Downloads2/part.stl", folderPath: "/Users/test/Downloads") == false)
    }

    @Test("Auto-categorization maps Gridfinity, Calibration, and Gear filenames to expected categories")
    @MainActor
    func autoCategorizationHeuristics() {
        let categories = PrintCategory.defaultSeeds.enumerated().map { idx, seed in
            PrintCategory(name: seed.name, iconName: seed.icon, colorHex: seed.hex, sortOrder: idx)
        }

        let binCat = FileScannerService.suggestCategory(
            fileName: "Gridfinity_1x1_Storage_Bin.stl",
            filePath: "/tmp/Gridfinity_1x1_Storage_Bin.stl",
            finderTags: [],
            availableCategories: categories
        )
        #expect(binCat?.name.contains("Organizers") == true)

        let cubeCat = FileScannerService.suggestCategory(
            fileName: "Calibration_XYZ_20mm_Cube.stl",
            filePath: "/tmp/Calibration_XYZ_20mm_Cube.stl",
            finderTags: [],
            availableCategories: categories
        )
        #expect(cubeCat?.name.contains("Calibration") == true)

        let gearCat = FileScannerService.suggestCategory(
            fileName: "Planetary_Spur_Gear_24T.stl",
            filePath: "/tmp/Planetary_Spur_Gear_24T.stl",
            finderTags: [],
            availableCategories: categories
        )
        #expect(gearCat?.name.contains("Functional") == true)
    }

    // MARK: - Slicer Hooks & Safe Shell Escaping

    @Test("Slicer placeholder expansion safely escapes spaces, quotes, and shell metacharacters")
    @MainActor
    func slicerPlaceholderEscaping() {
        let item = PrintFileItem(
            filePath: "/tmp/My Prints/Benchy's $(evil) Model.stl",
            fileName: "Benchy's $(evil) Model.stl",
            fileExtension: "stl",
            fileSize: 1000,
            dateModified: Date(),
            discoverySource: .manual,
            tags: ["PLA", "0.2mm"]
        )

        let expanded = SlicerService.expandPlaceholders(
            template: "echo {file} {name} {slicer}",
            items: [item],
            slicerName: "OrcaSlicer"
        )
        #expect(expanded.contains("'/tmp/My Prints/Benchy'\\''s $(evil) Model.stl'"))
        #expect(expanded.contains("'OrcaSlicer'"))

        let cliArgs = SlicerService.buildCLIArguments(template: "--load {file} --export-dir {dir}", items: [item])
        #expect(cliArgs == ["--load", "/tmp/My Prints/Benchy's $(evil) Model.stl", "--export-dir", "/tmp/My Prints"])
    }

    @Test("SlicerService executes custom CLI slicer, pre/post shell hooks, and programmatic Swift hooks")
    @MainActor
    func endToEndSlicerHookPipeline() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let modelURL = dir.appendingPathComponent("Test_Bracket.stl")
        SampleMeshGenerator.writeBinarySTL(
            triangles: SampleMeshGenerator.makeBoxTriangles(min: .zero, max: SIMD3<Float>(10, 10, 10)),
            headerText: "Test",
            to: modelURL
        )

        let logFile = dir.appendingPathComponent("hook_log.txt")
        let item = PrintFileItem(
            filePath: modelURL.path,
            fileName: modelURL.lastPathComponent,
            fileExtension: "stl",
            fileSize: 684,
            dateModified: Date(),
            discoverySource: .manual
        )

        let service = SlicerService(loadPersisted: false)
        service.hookConfig.syncFinderTagsOnSend = false
        service.hookConfig.autoUpdateStatusOnSend = true
        service.hookConfig.targetStatusOnSend = .queued
        service.hookConfig.enablePreSliceShellHook = true
        service.hookConfig.preSliceShellCommand = "echo PRE:{name} >> \(SlicerService.shellEscape(logFile.path))"
        service.hookConfig.enablePostSliceShellHook = true
        service.hookConfig.postSliceShellCommand = "echo POST:{slicer} >> \(SlicerService.shellEscape(logFile.path))"

        final class SpyHook: SlicerHook {
            let id = "spy"
            let name = "SpyHook"
            let stage: SlicerHookStage = .postSlice
            var invokedWithCount = 0
            func execute(context: SlicerHookContext) async -> SlicerHookResult {
                invokedWithCount = context.items.count
                return SlicerHookResult(hookName: name, succeeded: true, output: "Spy ran")
            }
        }
        let spy = SpyHook()
        service.registerHook(spy)

        let customCLISlicer = SlicerProfile(
            id: "test-cli",
            name: "TestCLISlicer",
            bundleIdentifier: nil,
            appPath: "/bin/echo",
            cliArgumentsTemplate: "SLICING {file}",
            useDirectCLIExecution: true,
            isBuiltIn: false
        )

        let succeeded = await service.sendToSlicer(items: [item], using: customCLISlicer)
        #expect(succeeded == true)
        #expect(item.sliceCount == 1)
        #expect(item.lastUsedSlicerName == "TestCLISlicer")
        #expect(item.printStatus == .queued)
        #expect(spy.invokedWithCount == 1)

        let logContents = try String(contentsOf: logFile, encoding: .utf8)
        #expect(logContents.contains("PRE:Test_Bracket"))
        #expect(logContents.contains("POST:TestCLISlicer"))
    }

    // MARK: - Filament Weight & 1.75mm Length Estimation

    @Test("Shell + infill filament estimator treats thin-walled models as ~100% solid and thick models as shell + infill")
    @MainActor
    func filamentLengthEstimation() {
        let item = PrintFileItem(
            filePath: "/tmp/model.stl",
            fileName: "model.stl",
            fileExtension: "stl",
            fileSize: 684,
            dateModified: Date(),
            discoverySource: .manual
        )

        // 1. 20mm cube: V = 8.0 cm³, S = 24.0 cm² -> shellFraction = 0.27, + 20% infill of remaining 0.73 = 0.416
        item.estimatedVolumeCm3 = 8.0
        item.surfaceAreaCm2 = 24.0
        #expect(abs(item.estimatedEffectiveFillFraction(wallThicknessMm: 1.0, infillPercent: 20.0) - 0.416) < 0.005)
        #expect(abs(item.estimatedPLAWeightGrams - 4.127) < 0.05)
        #expect(abs(item.estimatedFilamentLengthMeters - 1.384) < 0.02)

        // 2. Thin-walled fence/plate (2mm thick, 100x20x2mm): V = 4.0 cm³, S = 44.8 cm² -> 100% solid walls
        item.estimatedVolumeCm3 = 4.0
        item.surfaceAreaCm2 = 44.8
        #expect(abs(item.estimatedEffectiveFillFraction(wallThicknessMm: 1.0, infillPercent: 20.0) - 1.0) < 0.001)
        #expect(abs(item.estimatedPLAWeightGrams - 4.96) < 0.02)
        #expect(abs(item.estimatedFilamentLengthMeters - 1.663) < 0.01)

        // 3. 100% solid 1 kg spool check (~806.45 cm³ PLA = ~1000 g = ~335.3 m of 1.75mm filament)
        item.estimatedVolumeCm3 = 806.45
        item.surfaceAreaCm2 = 500.0
        #expect(abs(item.estimatedPLAWeightGrams(infillPercent: 100.0) - 1000.0) < 0.5)
        #expect(abs(item.estimatedFilamentLengthMeters(infillPercent: 100.0) - 335.28) < 0.5)
        #expect(item.formattedEstimatedFilamentLength(infillPercent: 100.0) == "~335.3 m")
    }

    // MARK: - Single Instance Guard

    @Test("SingleInstanceGuard prevents a second lock while held and allows re-acquisition after release")
    @MainActor
    func singleInstanceLockEnforcement() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let lockURL = dir.appendingPathComponent("instance.lock")
        let first = SingleInstanceGuard()
        let second = SingleInstanceGuard()

        #expect(first.tryAcquireLock(at: lockURL) == true)
        #expect(second.tryAcquireLock(at: lockURL) == false)

        let storedPID = try String(contentsOf: lockURL, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(storedPID == "\(ProcessInfo.processInfo.processIdentifier)")

        first.releaseLock()
        #expect(second.tryAcquireLock(at: lockURL) == true)
        second.releaseLock()
    }

    // MARK: - Local VLM Auto-Categorizer

    @Test("VLM vision model detection prefers Qwen2.5-VL / FastVLM over text-only LLMs")
    func vlmVisionModelSelection() {
        let installed = ["llama3.2:3b", "codellama:7b", "llava:7b", "qwen2.5vl:3b", "nomic-embed-text"]
        #expect(VLMCategorizerService.isLikelyVisionModel("qwen2.5vl:3b") == true)
        #expect(VLMCategorizerService.isLikelyVisionModel("gemma3:4b") == true)
        #expect(VLMCategorizerService.isLikelyVisionModel("llama3.2:3b") == false)
        #expect(VLMCategorizerService.isLikelyVisionModel("codellama:7b") == false)
        #expect(VLMCategorizerService.pickPreferredVisionModel(from: installed) == "qwen2.5vl:3b")
    }

    @Test("VLM JSON parser handles fenced JSON, matches existing categories, sanitizes tags, and supports new categories")
    @MainActor
    func vlmJSONParsingAndCategoryMatching() {
        let categories = PrintCategory.defaultSeeds.enumerated().map { idx, seed in
            PrintCategory(name: seed.name, iconName: seed.icon, colorHex: seed.hex, sortOrder: idx)
        }

        let fencedOutput = """
        Here is my analysis:
        ```json
        {
          "category": "Miniatures & Figurines",
          "isNewCategory": false,
          "confidence": 0.94,
          "tags": ["#gargoyle", "statue", "Statue", "gothic", "a"],
          "summary": "Crouching gothic gargoyle statue with sculpted wings."
        }
        ```
        """
        let suggestion = VLMCategorizerService.parseSuggestion(
            from: fencedOutput,
            itemFilePath: "/tmp/Gargoyle_Crouching.stl",
            fileName: "Gargoyle_Crouching.stl",
            existingCategories: categories,
            allowNewCategories: false,
            confidenceThreshold: 0.78,
            elapsedSeconds: 0.8
        )
        #expect(suggestion.errorMessage == nil)
        #expect(suggestion.suggestedCategoryName == "Miniatures & Figurines")
        #expect(suggestion.matchedCategoryID != nil)
        #expect(suggestion.isNewCategory == false)
        #expect(abs(suggestion.confidence - 0.94) < 0.001)
        #expect(suggestion.tags == ["gargoyle", "statue", "gothic"])
        #expect(suggestion.isSelected == true)

        // Slugified VLM category names must match existing categories instead of spawning duplicates
        for (slug, expected) in [
            ("functional-parts", "Functional Parts"),
            ("functional_parts", "Functional Parts"),
            ("calibration-test", "Calibration & Test"),
            ("household-and-mounts", "Household & Mounts"),
            ("organizers-gridfinity", "Organizers & Gridfinity")
        ] {
            let slugRes = VLMCategorizerService.parseSuggestion(
                from: "{\"category\": \"\(slug)\", \"isNewCategory\": true, \"confidence\": 0.9, \"tags\": [], \"summary\": \"\"}",
                itemFilePath: "/tmp/test.stl",
                fileName: "test.stl",
                existingCategories: categories,
                allowNewCategories: true,
                confidenceThreshold: 0.78,
                elapsedSeconds: 0.2
            )
            #expect(slugRes.suggestedCategoryName == expected)
            #expect(slugRes.matchedCategoryID != nil)
            #expect(slugRes.isNewCategory == false)
        }

        // New category allowed — slugs are formatted cleanly into Title Case
        let newCatOutput = """
        {"category": "tabletop-terrain", "isNewCategory": true, "confidence": 0.89, "tags": ["terrain", "fence"], "summary": "Gothic tabletop terrain."}
        """
        let newCatSuggestion = VLMCategorizerService.parseSuggestion(
            from: newCatOutput,
            itemFilePath: "/tmp/wrought-iron-fence.stl",
            fileName: "wrought-iron-fence.stl",
            existingCategories: categories,
            allowNewCategories: true,
            confidenceThreshold: 0.78,
            elapsedSeconds: 0.6
        )
        #expect(newCatSuggestion.suggestedCategoryName == "Tabletop Terrain")
        #expect(newCatSuggestion.matchedCategoryID == nil)
        #expect(newCatSuggestion.isNewCategory == true)
        #expect(newCatSuggestion.isSelected == true)
    }

    @Test("mergeDuplicateCategories collapses slugified duplicates into canonical categories and preserves models")
    @MainActor
    func mergeDuplicateSlugCategories() throws {
        let schema = Schema([PrintFileItem.self, PrintCategory.self, WatchedFolder.self])
        let container = try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
        )
        let ctx = container.mainContext

        let canonical = PrintCategory(name: "Functional Parts", sortOrder: 0)
        let dupHyphen = PrintCategory(name: "functional-parts", sortOrder: 6)
        let dupUnderscore = PrintCategory(name: "functional_parts", sortOrder: 7)
        let distinct = PrintCategory(name: "Keycaps", sortOrder: 8)
        ctx.insert(canonical)
        ctx.insert(dupHyphen)
        ctx.insert(dupUnderscore)
        ctx.insert(distinct)

        let item1 = PrintFileItem(filePath: "/tmp/a.stl", fileName: "a.stl", fileExtension: "stl", fileSize: 10, dateModified: Date(), category: dupHyphen)
        let item2 = PrintFileItem(filePath: "/tmp/b.stl", fileName: "b.stl", fileExtension: "stl", fileSize: 10, dateModified: Date(), category: dupUnderscore)
        let item3 = PrintFileItem(filePath: "/tmp/c.stl", fileName: "c.stl", fileExtension: "stl", fileSize: 10, dateModified: Date(), category: distinct)
        ctx.insert(item1)
        ctx.insert(item2)
        ctx.insert(item3)
        try ctx.save()

        let (removed, moved) = VLMCategorizerService.mergeDuplicateCategories(context: ctx)
        #expect(removed == 2)
        #expect(moved == 2)
        #expect(item1.category?.name == "Functional Parts")
        #expect(item2.category?.name == "Functional Parts")
        #expect(item3.category?.name == "Keycaps")

        let remainingCats = try ctx.fetch(FetchDescriptor<PrintCategory>())
        #expect(remainingCats.count == 2)
    }

    @Test("clearAllOrganizationMetadata wipes categories, tags, and notes while preserving indexed models and optional default seeds")
    @MainActor
    func clearAllOrganizationMetadataTest() throws {
        let schema = Schema([PrintFileItem.self, PrintCategory.self, WatchedFolder.self])
        let container = try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
        )
        let ctx = container.mainContext

        let catA = PrintCategory(name: "Custom Category", sortOrder: 0)
        let catB = PrintCategory(name: "Functional Parts", sortOrder: 1)
        ctx.insert(catA)
        ctx.insert(catB)

        let item = PrintFileItem(
            filePath: "/tmp/gear.stl",
            fileName: "gear.stl",
            fileExtension: "stl",
            fileSize: 2048,
            dateModified: Date(),
            category: catA,
            tags: ["pla", "gear"]
        )
        item.notes = "Print at 0.2mm"
        item.isFavorite = true
        item.triangleCount = 500
        ctx.insert(item)
        try ctx.save()

        let scanner = FileScannerService()

        // 1. Clear everything with no categories restored
        let (cleared1, deleted1) = scanner.clearAllOrganizationMetadata(context: ctx, restoreDefaultCategories: false)
        #expect(cleared1 == 1)
        #expect(deleted1 == 2)
        #expect(item.category == nil)
        #expect(item.tags.isEmpty)
        #expect(item.notes.isEmpty)
        #expect(item.isFavorite == true)
        #expect(item.triangleCount == 500)
        #expect(try ctx.fetch(FetchDescriptor<PrintCategory>()).isEmpty)
        #expect(try ctx.fetch(FetchDescriptor<PrintFileItem>()).count == 1)

        // 2. Clear and restore default categories
        item.tags = ["temp"]
        item.notes = "Temporary"
        try ctx.save()

        let (cleared2, _) = scanner.clearAllOrganizationMetadata(context: ctx, restoreDefaultCategories: true)
        #expect(cleared2 == 1)
        #expect(item.tags.isEmpty)
        #expect(item.notes.isEmpty)
        #expect(try ctx.fetch(FetchDescriptor<PrintCategory>()).count == PrintCategory.defaultSeeds.count)
    }

    @Test("VLM prompt embeds context, avoids part-noun/confidence leakage, and instructs referencing project/set names")
    func vlmPromptConstruction() {
        let prompt = VLMCategorizerService.buildClassificationPrompt(
            fileName: "Alice_2_L.stl",
            parentFolder: "Name Letters",
            groupTitle: "Alice",
            groupPartCount: 5,
            siblingPartNames: ["Alice_1_A", "Alice_3_I", "Alice_4_C", "Alice_5_E"],
            dimensions: "75.2 × 113.3 × 31.1 mm",
            volumeCm3: 7.48,
            surfaceAreaCm2: 92.4,
            triangleCount: 2388,
            subModelCount: 1,
            existingCategories: ["Functional Parts", "Miniatures & Figurines"],
            allowNewCategories: false
        )
        #expect(prompt.contains("75.2 × 113.3 × 31.1 mm"))
        #expect(prompt.contains("7.48 cm³"))
        #expect(prompt.contains("Functional Parts, Miniatures & Figurines"))
        #expect(prompt.contains("- Filename: Alice_2_L.stl"))
        #expect(prompt.contains("- Project folder: Name Letters"))
        #expect(prompt.contains("- Model set: \"Alice\" (5 files; other files in set: Alice_1_A, Alice_3_I, Alice_4_C, Alice_5_E)"))
        #expect(prompt.contains("explicitly include that name in the summary"))
        #expect(prompt.contains("Cross-check the 3D shape against readable labels in the filename"))
        // Guard against prompt-example leakage that previously poisoned small 3B VLM outputs
        #expect(!prompt.contains("handle, clip, lid, wall, or base"))
        #expect(!prompt.contains("\"confidence\": 0.85"))
        #expect(!prompt.contains("- Multi-part assembly:"))
    }

    @Test("VLM parseSuggestion strips generic/format noise tags and cleans quoted summaries")
    @MainActor
    func vlmTagNoiseFilteringAndSummaryCleanup() {
        let categories = PrintCategory.defaultSeeds.enumerated().map { idx, seed in
            PrintCategory(name: seed.name, iconName: seed.icon, colorHex: seed.hex, sortOrder: idx)
        }

        let raw = """
        {
          "category": "Miniatures & Figurines",
          "isNewCategory": false,
          "confidence": 0.91,
          "tags": ["Alice", "#Letter", "model", "component", "3d-print", "stl", "name-letters"],
          "summary": "\\"3D letter 'L' from the 'Alice' Name Letters set.\\""
        }
        """
        let suggestion = VLMCategorizerService.parseSuggestion(
            from: raw,
            itemFilePath: "/tmp/Name Letters/Alice_2_L.stl",
            fileName: "Alice_2_L.stl",
            existingCategories: categories,
            allowNewCategories: false,
            confidenceThreshold: 0.78,
            elapsedSeconds: 0.5
        )
        #expect(suggestion.errorMessage == nil)
        #expect(suggestion.tags == ["alice", "letter", "name-letters"])
        #expect(suggestion.summary == "3D letter 'L' from the 'Alice' Name Letters set.")
    }

    @Test("ThumbnailService uses steep front-elevated VLM camera for flat models and isometric view for tall 3D models")
    func vlmFlatModelCameraFraming() {
        // Flat extruded letter lying on XZ plane (40×6×50 mm)
        let flatVLM = ThumbnailService.cameraPlacement(
            boundingBoxMin: SCNVector3(-20, 0, -25),
            boundingBoxMax: SCNVector3(20, 6, 25),
            neutralClayStyle: true
        )
        #expect(flatVLM.usedFlatTopView == true)
        #expect(flatVLM.position.y > flatVLM.position.z * 2.0)

        // Normal UI thumbnail keeps standard isometric view
        let flatThumb = ThumbnailService.cameraPlacement(
            boundingBoxMin: SCNVector3(-20, 0, -25),
            boundingBoxMax: SCNVector3(20, 6, 25),
            neutralClayStyle: false
        )
        #expect(flatThumb.usedFlatTopView == false)

        // Tall 3D figurine (30×80×30 mm) keeps isometric view even in VLM clay mode
        let tallVLM = ThumbnailService.cameraPlacement(
            boundingBoxMin: SCNVector3(-15, 0, -15),
            boundingBoxMax: SCNVector3(15, 80, 15),
            neutralClayStyle: true
        )
        #expect(tallVLM.usedFlatTopView == false)
    }

    @Test("VLM project context unwraps archive/print-variant folders, omits generic roots, and embeds sibling assembly hints")
    func vlmProjectAndSiblingContextPrompt() {
        let watched = ["/Users/tester/Downloads", "/Users/tester/Documents/3D Printing/STL files"]

        // 1. Thingiverse `files/` wrapper -> unwraps to cleaned project name
        let shavingCtx = ModelGroupingService.meaningfulProjectContext(
            for: URL(fileURLWithPath: "/Users/tester/Documents/3D Printing/STL files/Shaving_Supplies_Stand__2741048/files/compromise.stl"),
            watchedFolderPaths: watched
        )
        #expect(shavingCtx.projectFolder == "Shaving Supplies Stand")
        #expect(shavingCtx.ancestorFolder == nil)

        // 2. Print-variant wrapper (`FDM_Multi_Color`) -> unwraps to parent project
        let terrainCtx = ModelGroupingService.meaningfulProjectContext(
            for: URL(fileURLWithPath: "/Users/tester/Downloads/Foldable_Terrain_Sample/FDM_Multi_Color/Armored_Sample_Floor_A_Clips_Hinge.3mf"),
            watchedFolderPaths: watched
        )
        #expect(terrainCtx.projectFolder == "Foldable Terrain Sample")
        #expect(terrainCtx.ancestorFolder == nil)

        // 3. Nested miniature pack preserves meaningful collection ancestor (`4-Environment`)
        let millCtx = ModelGroupingService.meaningfulProjectContext(
            for: URL(fileURLWithPath: "/Users/tester/Desktop/models/FreeMiniPack_All/4-Environment/OldMill_32mm_Unsupported/OldMill_32mm_1stWall_FDM.stl"),
            watchedFolderPaths: watched
        )
        #expect(millCtx.projectFolder == "OldMill 32mm")
        #expect(millCtx.ancestorFolder == "4 Environment")

        // 4. Generic watched folders omit folder noise entirely
        let looseCtx = ModelGroupingService.meaningfulProjectContext(
            for: URL(fileURLWithPath: "/Users/tester/Downloads/Gargoyle_Crouching.stl"),
            watchedFolderPaths: watched
        )
        #expect(looseCtx.projectFolder == nil)
        #expect(looseCtx.ancestorFolder == nil)

        let genericStlCtx = ModelGroupingService.meaningfulProjectContext(
            for: URL(fileURLWithPath: "/Users/tester/Documents/3D Printing/STL files/car-glasses-clip-v4.stl"),
            watchedFolderPaths: watched
        )
        #expect(genericStlCtx.projectFolder == nil)
        #expect(genericStlCtx.ancestorFolder == nil)

        // 5. Prompt includes project folder, collection folder, and sibling parts
        let prompt = VLMCategorizerService.buildClassificationPrompt(
            fileName: "Handle.stl",
            parentFolder: "Baby Sword Rattle",
            ancestorFolder: "Toys",
            groupTitle: "Baby Sword Rattle",
            groupPartCount: 6,
            siblingPartNames: ["Blade_2", "Jewel", "Pommel"],
            dimensions: "24.0 × 90.0 × 24.0 mm",
            volumeCm3: 14.2,
            surfaceAreaCm2: 88.0,
            triangleCount: 4200,
            subModelCount: 1,
            existingCategories: ["Functional Parts", "Cosplay & Props", "Miniatures & Figurines"],
            allowNewCategories: false
        )
        #expect(prompt.contains("- Filename: Handle.stl"))
        #expect(prompt.contains("- Project folder: Baby Sword Rattle"))
        #expect(prompt.contains("- Collection folder: Toys"))
        #expect(prompt.contains("- Model set: \"Baby Sword Rattle\" (6 files; other files in set: Blade_2, Jewel, Pommel)"))
    }

    // MARK: - Smart Multi-Part Model Grouping

    private func makeTestItem(
        path: String,
        fileSize: Int64 = 1000,
        category: PrintCategory? = nil
    ) -> PrintFileItem {
        let url = URL(fileURLWithPath: path)
        return PrintFileItem(
            filePath: path,
            fileName: url.lastPathComponent,
            fileExtension: url.pathExtension.lowercased(),
            fileSize: fileSize,
            dateModified: Date(),
            discoverySource: .watchedFolder,
            category: category
        )
    }

    @Test("ModelGroupingService groups cohesive project subfolders, unwraps archive wrappers, tolerates VLM category variance across parts, and excludes stray files")
    @MainActor
    func groupingCohesiveSubfoldersAndWrappers() {
        let watched = ["/Users/tester/Downloads"]
        let minisCat = PrintCategory(name: "Miniatures & Figurines", sortOrder: 0)
        let funcCat = PrintCategory(name: "Functional Parts", sortOrder: 1)
        let cosplayCat = PrintCategory(name: "Cosplay & Props", sortOrder: 2)

        // 1. Dedicated project folder with shared folder/file tokens + assembly file + mixed VLM categories
        let hogwarts1 = makeTestItem(path: "/Users/tester/Downloads/Hogwarts_Castle/hogwarts_part_1.3mf", fileSize: 50_000, category: minisCat)
        let hogwarts2 = makeTestItem(path: "/Users/tester/Downloads/Hogwarts_Castle/hogwarts_part_2.3mf", fileSize: 60_000, category: funcCat)
        let hogwartsAsm = makeTestItem(path: "/Users/tester/Downloads/Hogwarts_Castle/hogwarts_assembly.3mf", fileSize: 20_000, category: minisCat)

        // 2. Thingiverse/Printables `files/` wrapper subfolder with VLM category variance across parts
        let rattleBlade = makeTestItem(path: "/Users/tester/Downloads/Baby_Sword_Rattle_1411578/files/Blade_2.stl", fileSize: 12_000, category: minisCat)
        let rattleHandle = makeTestItem(path: "/Users/tester/Downloads/Baby_Sword_Rattle_1411578/files/Handle.stl", fileSize: 18_000, category: funcCat)
        let rattlePommel = makeTestItem(path: "/Users/tester/Downloads/Baby_Sword_Rattle_1411578/files/Pommel.stl", fileSize: 10_000, category: cosplayCat)

        // 3. Printables `-model_files` folder
        let marbleCorner = makeTestItem(path: "/Users/tester/Downloads/wall-mounted-marble-run-model_files/corner-v3.stl", fileSize: 8_000, category: funcCat)
        let marbleLoop = makeTestItem(path: "/Users/tester/Downloads/wall-mounted-marble-run-model_files/loop-track-v2.stl", fileSize: 9_000, category: minisCat)

        // 4. Non-archive project folder with an unrelated stray file dropped inside
        let whelp1 = makeTestItem(path: "/Users/tester/Downloads/warcraft_rumble_whelp_eggs/Warcraft_Rumble_Whelp_Eggs.stl", category: minisCat)
        let whelp2 = makeTestItem(path: "/Users/tester/Downloads/warcraft_rumble_whelp_eggs/Warcraft_Rumble_Whelp_Eggs_Base.stl", category: minisCat)
        let strayKeycap = makeTestItem(path: "/Users/tester/Downloads/warcraft_rumble_whelp_eggs/1.25u Blank.stl", category: funcCat)

        let entries = ModelGroupingService.groupItems(
            [hogwarts1, hogwarts2, hogwartsAsm, rattleBlade, rattleHandle, rattlePommel, marbleCorner, marbleLoop, whelp1, whelp2, strayKeycap],
            watchedFolderPaths: watched
        )

        // Expect 4 groups + 1 stray standalone keycap
        #expect(entries.count == 5)

        let groups: [ModelGroup] = entries.compactMap { entry in
            if case .group(let g) = entry { return g }
            return nil
        }
        let singles: [PrintFileItem] = entries.compactMap { entry in
            if case .single(let item) = entry { return item }
            return nil
        }

        #expect(groups.count == 4)
        #expect(singles.count == 1)
        #expect(singles.first?.filePath == strayKeycap.filePath)

        let hogwartsGroup = groups.first { $0.title == "Hogwarts Castle" }
        #expect(hogwartsGroup?.items.count == 3)
        #expect(hogwartsGroup?.reason == .projectFolder)
        #expect(hogwartsGroup?.primaryItem.filePath == hogwartsAsm.filePath)

        let rattleGroup = groups.first { $0.title == "Baby Sword Rattle" }
        #expect(rattleGroup?.items.count == 3)
        #expect(rattleGroup?.reason == .projectFolder)

        let marbleGroup = groups.first { $0.title == "Wall Mounted Marble Run" }
        #expect(marbleGroup?.items.count == 2)
    }

    @Test("ModelGroupingService avoids grouping dissimilar files in watched roots, generic STL folders, mixed subfolders, or conflicting weak folders")
    @MainActor
    func groupingAvoidsFalsePositives() {
        let watched = ["/Users/tester/Downloads"]
        let minisCat = PrintCategory(name: "Miniatures & Figurines", sortOrder: 0)
        let funcCat = PrintCategory(name: "Functional Parts", sortOrder: 1)
        let cosplayCat = PrintCategory(name: "Cosplay & Props", sortOrder: 2)

        // 1. Unrelated files directly inside watched Downloads folder
        let gargoyle = makeTestItem(path: "/Users/tester/Downloads/Gargoyle_Crouching.stl", category: minisCat)
        let nipple = makeTestItem(path: "/Users/tester/Downloads/3_4_npt_4_nipple.stl", category: funcCat)
        let compromise = makeTestItem(path: "/Users/tester/Downloads/compromise.stl", category: funcCat)

        // 2. Unrelated files inside a generic `STL files` container
        let ax = makeTestItem(path: "/Users/tester/Documents/3D Printing/STL files/Barbarian_Viking_Ax.stl", category: minisCat)
        let cap = makeTestItem(path: "/Users/tester/Documents/3D Printing/STL files/Cap_51mm.STL", category: funcCat)
        let clip = makeTestItem(path: "/Users/tester/Documents/3D Printing/STL files/car-glasses-clip-v4.stl", category: funcCat)

        // 3. Unrelated files inside a custom grab-bag subfolder
        let dragon = makeTestItem(path: "/Users/tester/Downloads/Weekend_Prints/dragon.stl", category: minisCat)
        let phoneStand = makeTestItem(path: "/Users/tester/Downloads/Weekend_Prints/phone_stand.stl", category: funcCat)
        let hoseAdapter = makeTestItem(path: "/Users/tester/Downloads/Weekend_Prints/hose_adapter.stl", category: funcCat)

        // 4. Weak assembly-word-only subfolder with conflicting categories (Category Consistency Veto)
        let conflictA = makeTestItem(path: "/Users/tester/Downloads/Mixed_Batch/helmet_stand.stl", category: cosplayCat)
        let conflictB = makeTestItem(path: "/Users/tester/Downloads/Mixed_Batch/cable_clip.stl", category: funcCat)

        let entries = ModelGroupingService.groupItems(
            [gargoyle, nipple, compromise, ax, cap, clip, dragon, phoneStand, hoseAdapter, conflictA, conflictB],
            watchedFolderPaths: watched
        )

        #expect(entries.count == 11)
        let groupCount = entries.filter {
            if case .group = $0 { return true }
            return false
        }.count
        #expect(groupCount == 0)
    }

    @Test("ModelGroupingService groups explicit multi-part stems, double extensions, and matching STL/3MF pairs inside generic folders")
    @MainActor
    func groupingSharedStemsInGenericFolder() {
        let watched = ["/Users/tester/Downloads"]

        let hogAsm = makeTestItem(path: "/Users/tester/Downloads/Hogwarts_-_assembly.3mf", fileSize: 30_000)
        let hog1 = makeTestItem(path: "/Users/tester/Downloads/Hogwarts_-_part_1.3mf", fileSize: 80_000)
        let hog2 = makeTestItem(path: "/Users/tester/Downloads/Hogwarts_-_part_2.3mf", fileSize: 90_000)

        let lichBase = makeTestItem(path: "/Users/tester/Desktop/AK_lichking.3mf", fileSize: 40_000)
        let lichCenter = makeTestItem(path: "/Users/tester/Desktop/AK_lichking-center-1.3mf.stl", fileSize: 20_000)
        let lichLeft = makeTestItem(path: "/Users/tester/Desktop/AK_lichking-left.3mf.stl", fileSize: 18_000)

        let tower = makeTestItem(path: "/Users/tester/Desktop/tower.stl", fileSize: 35_000)
        let towerTop = makeTestItem(path: "/Users/tester/Desktop/tower_top.stl", fileSize: 12_000)
        let towerBottom = makeTestItem(path: "/Users/tester/Desktop/tower_bottom.stl", fileSize: 14_000)

        let unrelated = makeTestItem(path: "/Users/tester/Downloads/Gargoyle_Crouching.stl", fileSize: 25_000)

        let entries = ModelGroupingService.groupItems(
            [hog1, unrelated, hogAsm, lichBase, hog2, lichCenter, lichLeft, tower, towerTop, towerBottom],
            watchedFolderPaths: watched
        )

        // Expect: Hogwarts (3), AK Lichking (3), Tower (3), standalone Gargoyle (1)
        #expect(entries.count == 4)

        let groups: [ModelGroup] = entries.compactMap { entry in
            if case .group(let g) = entry { return g }
            return nil
        }
        let singles: [PrintFileItem] = entries.compactMap { entry in
            if case .single(let item) = entry { return item }
            return nil
        }

        #expect(groups.count == 3)
        #expect(singles.count == 1)
        #expect(singles.first?.filePath == unrelated.filePath)

        let hogGroup = groups.first { $0.title == "Hogwarts" }
        #expect(hogGroup?.items.count == 3)
        #expect(hogGroup?.reason == .sharedStem)
        #expect(hogGroup?.primaryItem.filePath == hogAsm.filePath)

        let lichGroup = groups.first { $0.title == "AK lichking" }
        #expect(lichGroup?.items.count == 3)

        let towerGroup = groups.first { $0.title == "Tower" }
        #expect(towerGroup?.items.count == 3)
    }

    @Test("ModelGroupingService groups multi-level project folders across filament color, test, print-variant, deep wrapper, and custom sub-assembly subfolders")
    @MainActor
    func groupingMultiLevelProjectFolders() throws {
        let watched = ["/Users/tester/Desktop/models"]
        let minisCat = PrintCategory(name: "Miniatures & Figurines", sortOrder: 0)
        let funcCat = PrintCategory(name: "Functional Parts", sortOrder: 1)
        let decorCat = PrintCategory(name: "Home & Decor", sortOrder: 2)

        // 1. `tinyengineer` multi-level color & test subfolders with mixed VLM categories (27 parts across gold/, black/, test/)
        let tinyGold = [
            "DeskPad.3mf", "LampCap.3mf", "LampBase.3mf", "LampButton.3mf",
            "Head.3mf", "LaptopCase.3mf", "Mug.3mf", "BellyJoint.3mf",
            "Chest.3mf", "Bell.3mf", "Hat.3mf", "AiEmblem.3mf"
        ].map { makeTestItem(path: "/Users/tester/Desktop/models/tinyengineer/gold/\($0)", category: decorCat) }

        let tinyBlack = [
            "Neck.3mf", "BottomCover.3mf", "Belly.3mf", "Chair.3mf",
            "SeatRight.3mf", "ForearmRight.3mf", "LaptopScreen.3mf", "SeatLeft.3mf",
            "Coffee.3mf", "ForearmLeft.3mf", "UpperArm.3mf", "Desk.3mf", "DeskTop.3mf"
        ].map { makeTestItem(path: "/Users/tester/Desktop/models/tinyengineer/black/\($0)", category: minisCat) }

        let tinyTest = [
            "ServoSizingTester.3mf", "ScrewSizingTest.3mf"
        ].map { makeTestItem(path: "/Users/tester/Desktop/models/tinyengineer/test/\($0)", category: funcCat) }

        // 2. Print-variant subfolders (`FDM_Multi_Color/` + `FDM_Monochrome/`) collapse under `Foldable_Terrain_Sample`
        let terrainMulti = [
            "Armored_Sample.3mf", "Armored_Sample_Floor_A.3mf", "Armored_Sample_Floor_B.3mf"
        ].map { makeTestItem(path: "/Users/tester/Desktop/models/Foldable_Terrain_Sample/FDM_Multi_Color/\($0)", category: minisCat) }
        let terrainMono = [
            "Armored_Sample.stl", "Armored_Sample_Floor_A.stl", "Armored_Sample_Floor_B.stl"
        ].map { makeTestItem(path: "/Users/tester/Desktop/models/Foldable_Terrain_Sample/FDM_Monochrome/\($0)", category: minisCat) }

        // 3. 3-level custom sub-assembly folders (`IronMan_Mark85/Armor/Upper/`, `Armor/Lower/`, `Helmet/`)
        let ironMan = [
            makeTestItem(path: "/Users/tester/Desktop/models/IronMan_Mark85/Armor/Upper/Chest.stl", category: minisCat),
            makeTestItem(path: "/Users/tester/Desktop/models/IronMan_Mark85/Armor/Upper/Back.stl", category: minisCat),
            makeTestItem(path: "/Users/tester/Desktop/models/IronMan_Mark85/Armor/Lower/Pelvis.stl", category: minisCat),
            makeTestItem(path: "/Users/tester/Desktop/models/IronMan_Mark85/Armor/Lower/ThighLeft.stl", category: minisCat),
            makeTestItem(path: "/Users/tester/Desktop/models/IronMan_Mark85/Helmet/Faceplate.stl", category: minisCat),
            makeTestItem(path: "/Users/tester/Desktop/models/IronMan_Mark85/Helmet/Jaw.stl", category: minisCat)
        ]

        // 4. 4-level wrapper chain (`MyBot/v2/STLs/presupported/plate_1/` + `plate_2/`)
        let deepWrappers = [
            makeTestItem(path: "/Users/tester/Desktop/models/MyBot/v2/STLs/presupported/plate_1/chassis.stl", category: funcCat),
            makeTestItem(path: "/Users/tester/Desktop/models/MyBot/v2/STLs/presupported/plate_2/sensor_lid.stl", category: funcCat)
        ]

        let allItems = tinyGold + tinyBlack + tinyTest + terrainMulti + terrainMono + ironMan + deepWrappers
        let entries = ModelGroupingService.groupItems(allItems, watchedFolderPaths: watched)

        let groups: [ModelGroup] = entries.compactMap { if case .group(let g) = $0 { return g } else { return nil } }
        let singles: [PrintFileItem] = entries.compactMap { if case .single(let item) = $0 { return item } else { return nil } }

        #expect(singles.isEmpty)
        #expect(groups.count == 4)

        let tinyGroup = try #require(groups.first { $0.title == "Tinyengineer" })
        #expect(tinyGroup.items.count == 27)
        #expect(tinyGroup.reason == .projectFolder)
        #expect(tinyGroup.containerFolderURL.path == "/Users/tester/Desktop/models/tinyengineer")

        let terrainGroup = groups.first { $0.title == "Foldable Terrain Sample" }
        #expect(terrainGroup?.items.count == 6)

        let ironManGroup = groups.first { $0.title == "IronMan Mark85" }
        #expect(ironManGroup?.items.count == 6)

        let botGroup = groups.first { $0.title == "MyBot" }
        #expect(botGroup?.items.count == 2)

        // VLM project context also unwraps filament color & test subfolders to `Tinyengineer`
        let goldCtx = ModelGroupingService.meaningfulProjectContext(
            for: URL(fileURLWithPath: "/Users/tester/Desktop/models/tinyengineer/gold/DeskPad.3mf"),
            watchedFolderPaths: watched
        )
        #expect(goldCtx.projectFolder == "Tinyengineer")
        #expect(goldCtx.ancestorFolder == nil)
    }

    @Test("ModelGroupingService preserves independent models inside multi-level packs, nested archives, and collection folders")
    @MainActor
    func groupingMultiLevelAvoidsCollapsingCollectionsAndNestedArchives() {
        let watched = ["/Users/tester/Desktop/models"]
        let minisCat = PrintCategory(name: "Miniatures & Figurines", sortOrder: 0)
        let funcCat = PrintCategory(name: "Functional Parts", sortOrder: 1)

        // 1. Multi-level miniature pack (`FreeMiniPack_All/.../1-Heroes/`) with single-file 3MF folders and multi-file STL folders
        let hero3mfA = makeTestItem(path: "/Users/tester/Desktop/models/free-minis-fdm/FreeMiniPack_All/FreeMiniPack_All_3mf/1-Heroes/DorotheaThorn_32mm_3mf/DorotheaThorn_32mm_3mf.3mf", category: minisCat)
        let hero3mfB = makeTestItem(path: "/Users/tester/Desktop/models/free-minis-fdm/FreeMiniPack_All/FreeMiniPack_All_3mf/1-Heroes/YorickManAtArms_32mm_3mf/YorickManAtArms_32mm_3mf.3mf", category: minisCat)

        let heroStlA1 = makeTestItem(path: "/Users/tester/Desktop/models/free-minis-fdm/FreeMiniPack_All/FreeMiniPack_All_Unsupported/1-Heroes/DorotheaThorn_32mm_Unsupported/DorotheaThorn_32mm.stl", category: minisCat)
        let heroStlA2 = makeTestItem(path: "/Users/tester/Desktop/models/free-minis-fdm/FreeMiniPack_All/FreeMiniPack_All_Unsupported/1-Heroes/DorotheaThorn_32mm_Unsupported/DorotheaThorn_32mm_Base.stl", category: minisCat)
        let heroStlB1 = makeTestItem(path: "/Users/tester/Desktop/models/free-minis-fdm/FreeMiniPack_All/FreeMiniPack_All_Unsupported/1-Heroes/YorickManAtArms_32mm_Unsupported/YorickManAtArms_32mm_FDM.stl", category: minisCat)
        let heroStlB2 = makeTestItem(path: "/Users/tester/Desktop/models/free-minis-fdm/FreeMiniPack_All/FreeMiniPack_All_Unsupported/1-Heroes/YorickManAtArms_32mm_Unsupported/YorickManAtArms_32mm_Base_FDM.stl", category: minisCat)

        // 2. Accidental nested Thingiverse archive inside another Thingiverse archive
        let helmet1 = makeTestItem(path: "/Users/tester/Desktop/models/Space blasphemous inquisitor helmets - 6147201/files/blasphemous_1.stl", category: minisCat)
        let helmet2 = makeTestItem(path: "/Users/tester/Desktop/models/Space blasphemous inquisitor helmets - 6147201/files/blasphemous_2.stl", category: minisCat)
        let nestedStick = makeTestItem(path: "/Users/tester/Desktop/models/Space blasphemous inquisitor helmets - 6147201/MX keycap painting stick - 3240898/files/Keycap_painting_Holder.stl", category: funcCat)

        // 3. Collection folder containing two distinct multi-level projects (`Castle` and `Tavern`)
        let castle1 = makeTestItem(path: "/Users/tester/Desktop/models/Tabletop_Collection/Castle/Walls/castle_wall.stl", category: minisCat)
        let castle2 = makeTestItem(path: "/Users/tester/Desktop/models/Tabletop_Collection/Castle/Towers/castle_tower.stl", category: minisCat)
        let tavern1 = makeTestItem(path: "/Users/tester/Desktop/models/Tabletop_Collection/Tavern/Roof/tavern_roof.stl", category: minisCat)
        let tavern2 = makeTestItem(path: "/Users/tester/Desktop/models/Tabletop_Collection/Tavern/Door/tavern_door.stl", category: minisCat)

        // 4. Unrelated items across category subfolders and a top-level color folder directly inside watched root
        let mixedCatA = makeTestItem(path: "/Users/tester/Desktop/models/MyRandomCollection/Dragons/smaug.stl", category: minisCat)
        let mixedCatB = makeTestItem(path: "/Users/tester/Desktop/models/MyRandomCollection/Tools/wrench.stl", category: funcCat)
        let rootColorA = makeTestItem(path: "/Users/tester/Desktop/models/Black/dragon.stl", category: minisCat)
        let rootColorB = makeTestItem(path: "/Users/tester/Desktop/models/Black/phone_stand.stl", category: funcCat)

        let entries = ModelGroupingService.groupItems(
            [
                hero3mfA, hero3mfB,
                heroStlA1, heroStlA2, heroStlB1, heroStlB2,
                helmet1, helmet2, nestedStick,
                castle1, castle2, tavern1, tavern2,
                mixedCatA, mixedCatB, rootColorA, rootColorB
            ],
            watchedFolderPaths: watched
        )

        let groups: [ModelGroup] = entries.compactMap { if case .group(let g) = $0 { return g } else { return nil } }
        let singles: [PrintFileItem] = entries.compactMap { if case .single(let item) = $0 { return item } else { return nil } }

        // Expected 5 groups: DorotheaThorn 32mm (2), YorickManAtArms 32mm (2), Space blasphemous inquisitor helmets (2), Castle (2), Tavern (2)
        // Expected 7 singles: hero3mfA, hero3mfB, nestedStick, mixedCatA, mixedCatB, rootColorA, rootColorB
        #expect(groups.count == 5)
        #expect(singles.count == 7)

        let groupTitles = Set(groups.map(\.title))
        #expect(groupTitles.contains("DorotheaThorn 32mm"))
        #expect(groupTitles.contains("YorickManAtArms 32mm"))
        #expect(groupTitles.contains("Space blasphemous inquisitor helmets"))
        #expect(groupTitles.contains("Castle"))
        #expect(groupTitles.contains("Tavern"))

        let singlePaths = Set(singles.map(\.filePath))
        #expect(singlePaths.contains(hero3mfA.filePath))
        #expect(singlePaths.contains(hero3mfB.filePath))
        #expect(singlePaths.contains(nestedStick.filePath))
        #expect(singlePaths.contains(mixedCatA.filePath))
        #expect(singlePaths.contains(mixedCatB.filePath))
        #expect(singlePaths.contains(rootColorA.filePath))
        #expect(singlePaths.contains(rootColorB.filePath))
    }

    // MARK: - Regression Tests for Concurrency, Process Safety & Data Flows

    @Test("SlicerService URL template percent-encodes &, =, and + so category names do not split query params")
    @MainActor
    func slicerURLTemplateEncodesQueryDelimiters() {
        let cat = PrintCategory(name: "Organizers & Gridfinity", sortOrder: 0)
        let item = PrintFileItem(
            filePath: "/tmp/A&B=C+1.stl",
            fileName: "A&B=C+1.stl",
            fileExtension: "stl",
            fileSize: 100,
            dateModified: Date(),
            discoverySource: .manual,
            category: cat
        )

        let expanded = SlicerService.expandURLTemplate(
            template: "shortcuts://run-shortcut?name=Log&category={category}&file={file}",
            items: [item],
            slicerName: "Bambu Studio"
        )
        #expect(expanded.contains("category=Organizers%20%26%20Gridfinity"))
        #expect(expanded.contains("file=/tmp/A%26B%3DC%2B1.stl"))
        #expect(URL(string: expanded) != nil)
    }

    @Test("SlicerService executeShellCommand drains >128KB stderr and stdout concurrently without deadlocking")
    func slicerShellCommandLargeStderrDoesNotDeadlock() async {
        let cmd = "python3 -c 'import sys; sys.stderr.write(\"E\" * 150000); sys.stderr.flush(); sys.stdout.write(\"O\" * 150000); sys.stdout.flush()'"
        let (ok, output) = await SlicerService.executeShellCommand(cmd)
        #expect(ok == true)
        #expect(output.count >= 300_000)
    }

    @Test("VLM parseSuggestion leaves unrecognized category Uncategorized & unselected when allowNewCategories is false")
    @MainActor
    func vlmUnrecognizedCategoryDoesNotFallbackToFirst() {
        let categories = PrintCategory.defaultSeeds.enumerated().map { idx, seed in
            PrintCategory(name: seed.name, iconName: seed.icon, colorHex: seed.hex, sortOrder: idx)
        }

        let suggestion = VLMCategorizerService.parseSuggestion(
            from: "{\"category\": \"Completely Unknown Niche\", \"isNewCategory\": true, \"confidence\": 0.96, \"tags\": [\"niche\"], \"summary\": \"Unknown.\"}",
            itemFilePath: "/tmp/mystery.stl",
            fileName: "mystery.stl",
            existingCategories: categories,
            allowNewCategories: false,
            confidenceThreshold: 0.78,
            elapsedSeconds: 0.3
        )
        #expect(suggestion.errorMessage == nil)
        #expect(suggestion.suggestedCategoryName == "Uncategorized")
        #expect(suggestion.matchedCategoryID == nil)
        #expect(suggestion.isNewCategory == false)
        #expect(suggestion.isSelected == false)
    }

    @Test("MeshLoaderService skips non-finite STL vertices safely and clones independent geometries")
    func meshLoaderNonFiniteVerticesAndIndependentGeometryClone() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        var tris = SampleMeshGenerator.makeBoxTriangles(
            min: SIMD3<Float>(0, 0, 0),
            max: SIMD3<Float>(10, 10, 10)
        )
        // Inject a malformed triangle with NaN/Inf coordinates
        tris.append((SIMD3<Float>(.nan, 0, 0), SIMD3<Float>(.infinity, 1, 2), SIMD3<Float>(0, 0, 1)))

        let url = dir.appendingPathComponent("nan_vertex_test.stl")
        #expect(SampleMeshGenerator.writeBinarySTL(triangles: tris, headerText: "NaN Test", to: url))

        let loaded = try await MeshLoaderService.loadMesh(at: url)
        #expect(loaded.metadata.triangleCount == 12)
        #expect(abs(loaded.metadata.dimensionX - 10.0) < 0.01)

        // Mutating a clone's material must not mutate the cached rootNode's geometry material
        let cloneA = MeshLoaderService.cloneWithIndependentGeometry(loaded.rootNode)
        let cloneB = MeshLoaderService.cloneWithIndependentGeometry(loaded.rootNode)
        let origGeo = loaded.rootNode.childNodes.first?.geometry
        let geoA = cloneA.childNodes.first?.geometry
        let geoB = cloneB.childNodes.first?.geometry
        #expect(origGeo !== geoA)
        #expect(geoA !== geoB)
    }

    @Test("FileScannerService analyzeUnprocessedMeshes marks failed files with sentinel so they are not re-analyzed forever")
    @MainActor
    func meshAnalysisDoesNotLoopOnMissingFiles() async throws {
        let schema = Schema([PrintFileItem.self, PrintCategory.self, WatchedFolder.self])
        let container = try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
        )
        let ctx = container.mainContext

        let missing = PrintFileItem(
            filePath: "/tmp/does_not_exist_\(UUID().uuidString).stl",
            fileName: "missing.stl",
            fileExtension: "stl",
            fileSize: 100,
            dateModified: Date()
        )
        ctx.insert(missing)
        try ctx.save()

        let scanner = FileScannerService()
        await scanner.analyzeUnprocessedMeshes(context: ctx)

        #expect(missing.meshAnalyzed == true)
        #expect(missing.surfaceAreaCm2 < 0)

        // Ensure the pending predicate no longer selects this item
        let pending = try ctx.fetch(FetchDescriptor<PrintFileItem>(
            predicate: #Predicate { $0.meshAnalyzed == false || $0.surfaceAreaCm2 == 0 }
        ))
        #expect(pending.isEmpty)
    }

    @Test("ModelGroupingService.groupItemsAsync produces identical groups off the main actor")
    @MainActor
    func asyncGroupingMatchesSyncGrouping() async {
        let watched = ["/Users/tester/Downloads"]
        let items = [
            makeTestItem(path: "/Users/tester/Downloads/Castle_123456/files/wall.stl", fileSize: 10_000),
            makeTestItem(path: "/Users/tester/Downloads/Castle_123456/files/tower.stl", fileSize: 20_000),
            makeTestItem(path: "/Users/tester/Downloads/dragon_part_1.stl", fileSize: 15_000),
            makeTestItem(path: "/Users/tester/Downloads/dragon_part_2.stl", fileSize: 12_000),
            makeTestItem(path: "/Users/tester/Downloads/solo_clip.stl", fileSize: 5_000)
        ]

        let syncEntries = ModelGroupingService.groupItems(items, watchedFolderPaths: watched)
        let asyncEntries = await ModelGroupingService.groupItemsAsync(items, watchedFolderPaths: watched)

        #expect(asyncEntries.map(\.id) == syncEntries.map(\.id))
        #expect(asyncEntries.map { $0.allItems.map(\.filePath) } == syncEntries.map { $0.allItems.map(\.filePath) })
    }

    @Test("ThumbnailService isolates cache entries by target size so small AI-sheet previews never pollute grid cards")
    @MainActor
    func thumbnailServiceIsolatesBySizeAndMtime() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let cubeURL = dir.appendingPathComponent("SizeCacheTest.stl")
        let tris = SampleMeshGenerator.makeBoxTriangles(
            min: SIMD3<Float>(-10, -10, 0),
            max: SIMD3<Float>(10, 10, 20)
        )
        #expect(SampleMeshGenerator.writeBinarySTL(triangles: tris, headerText: "Thumb Test", to: cubeURL))

        ThumbnailService.shared.clearCache()

        let smallSize = CGSize(width: 96, height: 72)
        let gridSize = CGSize(width: 240, height: 180)
        let smallThumb = await ThumbnailService.shared.thumbnail(for: cubeURL, size: smallSize)
        #expect(smallThumb != nil)

        // Small AI-sheet thumbnail must NOT satisfy a cache lookup for the larger grid card size
        #expect(ThumbnailService.shared.cachedThumbnail(for: cubeURL.path, size: smallSize) != nil)
        #expect(ThumbnailService.shared.cachedThumbnail(for: cubeURL.path, size: gridSize) == nil)
    }

    @Test("PrintStatus excludes removed printing status and safely maps legacy stored values")
    @MainActor
    func printStatusExcludesPrintingAndMigratesLegacyValues() throws {
        #expect(PrintStatus.allCases == [.unprinted, .queued, .printed, .failed])
        #expect(PrintStatus(rawValue: "printing") == nil)

        let item = makeTestItem(path: "/tmp/legacy-printing.stl")
        item.printStatusRaw = "printing"
        #expect(item.printStatus == .queued)

        let legacyHookJSON = Data("""
        {
            "autoUpdateStatusOnSend": false,
            "targetStatusOnSend": "printing",
            "syncFinderTagsOnSend": false,
            "preSliceShellCommand": "echo hi"
        }
        """.utf8)
        let decoded = try JSONDecoder().decode(SlicerHookConfiguration.self, from: legacyHookJSON)
        #expect(decoded.targetStatusOnSend == .queued)
        #expect(decoded.autoUpdateStatusOnSend == false)
        #expect(decoded.syncFinderTagsOnSend == false)
        #expect(decoded.preSliceShellCommand == "echo hi")
    }

    // MARK: - Download Provenance (kMDItemWhereFroms)

    @Test("DownloadProvenanceService selects model pages over CDN downloads, canonicalizes known URLs, infers designers, and rejects non-web schemes")
    func downloadProvenanceURLResolutionAndValidation() throws {
        // 1. Printables CDN + referrer page -> picks referrer page
        let printables = DownloadProvenanceService.extractProvenance(fromWhereFroms: [
            "https://files.printables.com/media/prints/123456/stls/987654_abc/bin.stl",
            "https://www.printables.com/model/123456-gridfinity-bin"
        ])
        #expect(printables.sourceURL == "https://www.printables.com/model/123456-gridfinity-bin")
        let printablesURL = try #require(printables.sourceURL.flatMap(URL.init(string:)))
        #expect(DownloadProvenanceService.displaySiteName(for: printablesURL) == "Printables")

        // 2. Printables CDN only -> canonicalizes to model page
        let printablesCDNOnly = DownloadProvenanceService.extractProvenance(fromWhereFroms: [
            "https://files.printables.com/media/prints/554433/stls/112233/tray.stl"
        ])
        #expect(printablesCDNOnly.sourceURL == "https://www.printables.com/model/554433")

        // 3. MakerWorld expiring CDN + model page -> picks model page
        let makerWorld = DownloadProvenanceService.extractProvenance(fromWhereFroms: [
            "https://makerworld.bblmw.com/makerworld/model/US999/instances/1/dragon.3mf?Expires=1700000000",
            "https://makerworld.com/en/models/456789-articulated-dragon"
        ])
        #expect(makerWorld.sourceURL == "https://makerworld.com/en/models/456789-articulated-dragon")
        let makerWorldURL = try #require(makerWorld.sourceURL.flatMap(URL.init(string:)))
        #expect(DownloadProvenanceService.displaySiteName(for: makerWorldURL) == "MakerWorld")

        // 4. Thingiverse zip download -> canonicalizes to thing page
        let thingiverse = DownloadProvenanceService.extractProvenance(fromWhereFroms: [
            "https://www.thingiverse.com/thing:2741048/zip"
        ])
        #expect(thingiverse.sourceURL == "https://www.thingiverse.com/thing:2741048")
        let thingiverseURL = try #require(thingiverse.sourceURL.flatMap(URL.init(string:)))
        #expect(DownloadProvenanceService.displaySiteName(for: thingiverseURL) == "Thingiverse")

        // 5. Thangs referrer extracts designer and page URL
        let thangs = DownloadProvenanceService.extractProvenance(fromWhereFroms: [
            "https://storage.googleapis.com/thangs-prod/tile.stl",
            "https://thangs.com/designer/Multiboard/3d-model/8x8%20Core%20Tile-974217"
        ])
        #expect(thangs.sourceURL == "https://thangs.com/designer/Multiboard/3d-model/8x8%20Core%20Tile-974217")
        #expect(thangs.designer == "Multiboard")

        // 6. GitHub release asset -> picks release page and repo owner as designer
        let github = DownloadProvenanceService.extractProvenance(fromWhereFroms: [
            "https://objects.githubusercontent.com/github-production-release-asset/bracket.stl",
            "https://github.com/VoronDesign/Voron-2/releases/tag/v2.4r2"
        ])
        #expect(github.sourceURL == "https://github.com/VoronDesign/Voron-2/releases/tag/v2.4r2")
        #expect(github.designer == "VoronDesign")

        // 7. Search engine referrer does not override actual model download host
        let searchReferrer = DownloadProvenanceService.extractProvenance(fromWhereFroms: [
            "https://example.org/models/bracket.stl",
            "https://www.google.com/"
        ])
        #expect(searchReferrer.sourceURL == "https://example.org/models/bracket.stl")

        // 8. Reject non-http(s) URLs
        #expect(DownloadProvenanceService.validatedWebURL(from: "javascript:alert(1)") == nil)
        #expect(DownloadProvenanceService.validatedWebURL(from: "file:///etc/passwd") == nil)
        #expect(DownloadProvenanceService.validatedWebURL(from: "ftp://example.com/part.stl") == nil)
        #expect(DownloadProvenanceService.validatedWebURL(from: "   ") == nil)
        #expect(DownloadProvenanceService.validatedWebURL(from: "https://www.printables.com/model/123")?.host == "www.printables.com")
    }

    @Test("DownloadProvenanceService reads com.apple.metadata:kMDItemWhereFroms from files and unpacked ancestor folders")
    func downloadProvenanceExtendedAttributeReading() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        // Direct file xattr
        let fileURL = dir.appendingPathComponent("Direct_Download.stl")
        #expect(SampleMeshGenerator.writeBinarySTL(
            triangles: SampleMeshGenerator.makeBoxTriangles(min: .zero, max: SIMD3<Float>(10, 10, 10)),
            headerText: "Direct",
            to: fileURL
        ))
        let wroteDirect = DownloadProvenanceService.writeWhereFroms([
            "https://files.printables.com/media/prints/424242/stls/part.stl",
            "https://www.printables.com/model/424242-cable-clip"
        ], to: fileURL)
        #expect(wroteDirect == true)

        let directProv = DownloadProvenanceService.readProvenance(for: fileURL)
        #expect(directProv.sourceURL == "https://www.printables.com/model/424242-cable-clip")

        // Unpacked zip folder fallback (xattr on project folder, nested under `files/`)
        let projectDir = dir.appendingPathComponent("Baby_Sword_Rattle_1411578", isDirectory: true)
        let filesSubdir = projectDir.appendingPathComponent("files", isDirectory: true)
        try FileManager.default.createDirectory(at: filesSubdir, withIntermediateDirectories: true)

        let wroteFolder = DownloadProvenanceService.writeWhereFroms([
            "https://www.thingiverse.com/thing:1411578/zip",
            "https://www.thingiverse.com/thing:1411578"
        ], to: projectDir)
        #expect(wroteFolder == true)

        let nestedPartURL = filesSubdir.appendingPathComponent("Handle.stl")
        #expect(SampleMeshGenerator.writeBinarySTL(
            triangles: SampleMeshGenerator.makeBoxTriangles(min: .zero, max: SIMD3<Float>(10, 10, 10)),
            headerText: "Nested",
            to: nestedPartURL
        ))

        let nestedProv = DownloadProvenanceService.readProvenance(for: nestedPartURL)
        #expect(nestedProv.sourceURL == "https://www.thingiverse.com/thing:1411578")
    }

    @Test("FileScannerService persists kMDItemWhereFroms provenance into SwiftData and backfills without overwriting user edits")
    @MainActor
    func fileIngestionPersistsAndBackfillsProvenance() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let modelURL = dir.appendingPathComponent("Multiboard_Tile.stl")
        #expect(SampleMeshGenerator.writeBinarySTL(
            triangles: SampleMeshGenerator.makeBoxTriangles(min: .zero, max: SIMD3<Float>(20, 20, 5)),
            headerText: "Tile",
            to: modelURL
        ))
        #expect(DownloadProvenanceService.writeWhereFroms([
            "https://storage.googleapis.com/thangs-prod/tile.stl",
            "https://thangs.com/designer/KeepMaking/3d-model/Multiboard-Tile-974217"
        ], to: modelURL))

        let schema = Schema([PrintFileItem.self, PrintCategory.self, WatchedFolder.self])
        let container = try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
        )
        let ctx = container.mainContext
        let scanner = FileScannerService()

        // 1. Fresh import reads kMDItemWhereFroms and persists sourceURL & designer
        let added = await scanner.importURLs([modelURL], into: ctx)
        #expect(added == 1)

        let items = try ctx.fetch(FetchDescriptor<PrintFileItem>())
        #expect(items.count == 1)
        let item = try #require(items.first)
        #expect(item.sourceURL == "https://thangs.com/designer/KeepMaking/3d-model/Multiboard-Tile-974217")
        #expect(item.resolvedSourceURL?.absoluteString == "https://thangs.com/designer/KeepMaking/3d-model/Multiboard-Tile-974217")
        #expect(item.sourceHostDisplayName == "Thangs")
        #expect(item.designer == "KeepMaking")
        #expect(item.license == nil)

        // 2. Manual user edits to designer & license persist and are NOT overwritten on re-import
        item.designer = "Custom Designer"
        item.license = "CC BY-NC-SA 4.0"
        item.sourceURL = nil // Simulate legacy record missing sourceURL to test backfill
        try ctx.save()

        let addedAgain = await scanner.importURLs([modelURL], into: ctx)
        #expect(addedAgain == 0)
        #expect(item.sourceURL == "https://thangs.com/designer/KeepMaking/3d-model/Multiboard-Tile-974217")
        #expect(item.designer == "Custom Designer")
        #expect(item.license == "CC BY-NC-SA 4.0")
    }

    @Test("DownloadProvenanceService recovers exact model URLs when browsers strip cross-origin referrers to bare site origins")
    @MainActor
    func crossOriginBareReferrerRecovery() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        // 1. MakerWorld DSM CDN URL + bare origin referrer -> canonical model URL (NOT bare https://makerworld.com/)
        let mwCDN = DownloadProvenanceService.extractProvenance(fromWhereFroms: [
            "https://makerworld.bblmw.com/makerworld/model/DSM00000001200654/msfile/dragon.3mf",
            "https://makerworld.com/"
        ])
        #expect(mwCDN.sourceURL == "https://makerworld.com/en/models/1200654")
        #expect(DownloadProvenanceService.isBareOriginURL(mwCDN.sourceURL) == false)

        // 2. Printables CDN URL + bare origin referrer -> canonical model URL (NOT bare https://www.printables.com/)
        let printablesBareRef = DownloadProvenanceService.extractProvenance(fromWhereFroms: [
            "https://files.printables.com/media/prints/987654/stls/1111_abc/clip.stl",
            "https://www.printables.com/"
        ])
        #expect(printablesBareRef.sourceURL == "https://www.printables.com/model/987654")

        // 3. MakerWorld .3mf with opaque US CDN URL + bare origin referrer -> reads DesignModelId, ProfileId, Designer & License from 3D/3dmodel.model
        let staging = dir.appendingPathComponent("mw_stage", isDirectory: true)
        let modelDir = staging.appendingPathComponent("3D", isDirectory: true)
        try FileManager.default.createDirectory(at: modelDir, withIntermediateDirectories: true)
        let mwXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <model unit="millimeter" xmlns="http://schemas.microsoft.com/3dmanufacturing/core/2015/02">
          <metadata name="Application">BambuStudio-01.10.02.76</metadata>
          <metadata name="DesignModelId">456789</metadata>
          <metadata name="ProfileId">987654</metadata>
          <metadata name="Designer">Clockspring3D</metadata>
          <metadata name="License">Standard Digital File License</metadata>
          <resources>
            <object id="1" type="model">
              <mesh>
                <vertices>
                  <vertex x="0" y="0" z="0" />
                  <vertex x="10" y="0" z="0" />
                  <vertex x="0" y="10" z="0" />
                </vertices>
                <triangles>
                  <triangle v1="0" v2="1" v3="2" />
                </triangles>
              </mesh>
            </object>
          </resources>
          <build>
            <item objectid="1" />
          </build>
        </model>
        """
        try mwXML.write(to: modelDir.appendingPathComponent("3dmodel.model"), atomically: true, encoding: .utf8)

        let mw3MFURL = dir.appendingPathComponent("MakerWorld_Model.3mf")
        let zipProc = Process()
        zipProc.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zipProc.currentDirectoryURL = staging
        zipProc.arguments = ["-q", "-r", mw3MFURL.path, "3D"]
        try zipProc.run()
        zipProc.waitUntilExit()
        #expect(zipProc.terminationStatus == 0)

        #expect(DownloadProvenanceService.writeWhereFroms([
            "https://makerworld.bblmw.com/makerworld/model/USa2397bf7a223fe/msfile/model.3mf?Expires=1700000000",
            "https://makerworld.com/"
        ], to: mw3MFURL))

        let mwProv = DownloadProvenanceService.readProvenance(for: mw3MFURL)
        #expect(mwProv.sourceURL == "https://makerworld.com/en/models/456789#profileId-987654")
        #expect(mwProv.designer == "Clockspring3D")
        #expect(mwProv.license == "Standard Digital File License")

        // 4. Thingiverse unpacked zip with bare referrer + README.txt & LICENSE.txt
        let tvProject = dir.appendingPathComponent("Shaving_Supplies_Stand__2741048", isDirectory: true)
        let tvFiles = tvProject.appendingPathComponent("files", isDirectory: true)
        try FileManager.default.createDirectory(at: tvFiles, withIntermediateDirectories: true)
        try "Shaving Supplies Stand by MakerJoe on Thingiverse: https://www.thingiverse.com/thing:2741048\n".write(
            to: tvProject.appendingPathComponent("README.txt"),
            atomically: true,
            encoding: .utf8
        )
        try "This thing was created by Thingiverse user MakerJoe, and is licensed under cc-by-nc-sa.\n".write(
            to: tvProject.appendingPathComponent("LICENSE.txt"),
            atomically: true,
            encoding: .utf8
        )
        let tvPartURL = tvFiles.appendingPathComponent("stand.stl")
        #expect(SampleMeshGenerator.writeBinarySTL(
            triangles: SampleMeshGenerator.makeBoxTriangles(min: .zero, max: SIMD3<Float>(10, 10, 10)),
            headerText: "Stand",
            to: tvPartURL
        ))
        #expect(DownloadProvenanceService.writeWhereFroms([
            "https://cdn.thingiverse.com/assets/ab/cd/stand.stl",
            "https://www.thingiverse.com/"
        ], to: tvPartURL))

        let tvProv = DownloadProvenanceService.readProvenance(for: tvPartURL)
        #expect(tvProv.sourceURL == "https://www.thingiverse.com/thing:2741048")
        #expect(tvProv.designer == "MakerJoe")
        #expect(tvProv.license == "CC BY-NC-SA 4.0")

        // 5. Thingiverse unpacked folder WITHOUT README still recovers thing ID when whereFroms confirms Thingiverse
        let tvNoReadme = dir.appendingPathComponent("Baby_Sword_Rattle_1411578", isDirectory: true)
        try FileManager.default.createDirectory(at: tvNoReadme, withIntermediateDirectories: true)
        let tvNoReadmePart = tvNoReadme.appendingPathComponent("Handle.stl")
        #expect(SampleMeshGenerator.writeBinarySTL(
            triangles: SampleMeshGenerator.makeBoxTriangles(min: .zero, max: SIMD3<Float>(10, 10, 10)),
            headerText: "Handle",
            to: tvNoReadmePart
        ))
        #expect(DownloadProvenanceService.writeWhereFroms([
            "https://cdn.thingiverse.com/assets/12/34/handle.stl",
            "https://www.thingiverse.com/"
        ], to: tvNoReadmePart))

        let tvFolderProv = DownloadProvenanceService.readProvenance(for: tvNoReadmePart)
        #expect(tvFolderProv.sourceURL == "https://www.thingiverse.com/thing:1411578")

        // 6. Existing SwiftData item with a previously saved bare origin URL upgrades automatically on rescan/import
        let schema = Schema([PrintFileItem.self, PrintCategory.self, WatchedFolder.self])
        let container = try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
        )
        let ctx = container.mainContext
        let staleItem = PrintFileItem(
            filePath: mw3MFURL.path,
            fileName: mw3MFURL.lastPathComponent,
            fileExtension: "3mf",
            fileSize: 100,
            dateModified: Date(),
            sourceURL: "https://makerworld.com/"
        )
        ctx.insert(staleItem)
        try ctx.save()
        #expect(staleItem.isSourceURLBareOrigin == true)

        let scanner = FileScannerService()
        _ = await scanner.importURLs([mw3MFURL], into: ctx)
        #expect(staleItem.sourceURL == "https://makerworld.com/en/models/456789#profileId-987654")
        #expect(staleItem.isSourceURLBareOrigin == false)
        #expect(staleItem.designer == "Clockspring3D")
        #expect(staleItem.license == "Standard Digital File License")

        // 7. New Printables UUID CDN download + bare homepage referrer -> stays honest bare origin & builds clean Printables search URL
        let printablesUUID = DownloadProvenanceService.extractProvenance(fromWhereFroms: [
            "https://files.printables.com/media/prints/01b5e85b-aaff-4539-823b-6226fce21aaa/stls/10400456_c93b8307-debc-4f1b-b2b6-e03d22da173d_62414e43-c26d-4c1e-9ef4-fc1643b740a5/main-paint-station.stl",
            "https://www.printables.com/"
        ])
        #expect(printablesUUID.sourceURL == "https://www.printables.com/")
        #expect(DownloadProvenanceService.isBareOriginURL(printablesUUID.sourceURL) == true)

        let query = DownloadProvenanceService.suggestedSearchQuery(
            for: URL(fileURLWithPath: "/Users/tester/Downloads/main-paint-station.stl"),
            watchedFolderPaths: ["/Users/tester/Downloads"]
        )
        #expect(query == "paint station")
        let printablesHomeURL = try #require(URL(string: "https://www.printables.com/"))
        let searchURL = DownloadProvenanceService.siteSearchURL(
            for: printablesHomeURL,
            query: query
        )
        #expect(searchURL?.absoluteString == "https://www.printables.com/search/models?q=paint%20station")

        // CamelCase + version/part noise stripping & group title preference
        #expect(
            DownloadProvenanceService.suggestedSearchQuery(
                for: URL(fileURLWithPath: "/Users/tester/Downloads/MainPaintStation_v2_base_04mm.stl"),
                watchedFolderPaths: ["/Users/tester/Downloads"]
            ) == "Paint Station"
        )
        #expect(
            DownloadProvenanceService.suggestedSearchQuery(
                for: URL(fileURLWithPath: "/Users/tester/Downloads/main-paint-station.stl"),
                groupTitle: "Modular Paint Station",
                watchedFolderPaths: ["/Users/tester/Downloads"]
            ) == "Modular Paint Station"
        )
    }

    @Test("DownloadProvenanceService parses trailing .3mf metadata after </build>, ignores placeholder tags, and repairs cross-site provenance on manual refresh")
    func trailing3MFMetadataAndManualRefreshResolution() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        // 1. Production-extension .3mf with DesignModelId/DesignProfileId appended AFTER </build>
        let trailingNumericXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <model xmlns="http://schemas.microsoft.com/3dmanufacturing/core/2015/02" xmlns:p="http://schemas.microsoft.com/3dmanufacturing/production/2015/06" unit="millimeter">
          <metadata name="Application">BambuStudio-02.06.00.51</metadata>
          <metadata name="Designer">Cadel</metadata>
          <metadata name="License">Standard Digital File License</metadata>
          <resources>
            <object id="2" type="model">
              <components>
                <component p:path="/3D/Objects/object_4.model" objectid="1" />
              </components>
            </object>
          </resources>
          <build>
            <item objectid="2" />
          </build>
          <metadata name="CopyRight">[]</metadata>
          <metadata name="ProfileUserName">Cadel</metadata>
          <metadata name="DesignRegion">US</metadata>
          <metadata name="DesignModelId">DSM00000001200654</metadata>
          <metadata name="DesignProfileId">823307567</metadata>
        </model>
        """
        let trailingNumericProv = DownloadProvenanceService.extractProvenance(from3MFModelHeader: trailingNumericXML)
        #expect(trailingNumericProv.sourceURL == "https://makerworld.com/en/models/1200654#profileId-823307567")
        #expect(trailingNumericProv.designer == "Cadel")
        #expect(trailingNumericProv.license == "Standard Digital File License")

        // Verify end-to-end zip extraction on a Production-Extension .3mf (where <resources> has <components>, no <mesh>)
        let staging = dir.appendingPathComponent("prod_3mf", isDirectory: true)
        let modelDir = staging.appendingPathComponent("3D", isDirectory: true)
        try FileManager.default.createDirectory(at: modelDir, withIntermediateDirectories: true)
        try trailingNumericXML.write(to: modelDir.appendingPathComponent("3dmodel.model"), atomically: true, encoding: .utf8)

        let prod3MFURL = dir.appendingPathComponent("Arthas_Trailing.3mf")
        let zipProc = Process()
        zipProc.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zipProc.currentDirectoryURL = staging
        zipProc.arguments = ["-q", "-r", prod3MFURL.path, "3D"]
        try zipProc.run()
        zipProc.waitUntilExit()
        #expect(zipProc.terminationStatus == 0)

        let diskProv = DownloadProvenanceService.read3MFMetadataProvenance(at: prod3MFURL)
        #expect(diskProv.sourceURL == "https://makerworld.com/en/models/1200654#profileId-823307567")
        #expect(diskProv.designer == "Cadel")
        #expect(diskProv.license == "Standard Digital File License")

        // 2. Trailing CopyRight="[]" placeholder is ignored when License is absent
        let placeholderXML = """
        <?xml version="1.0" encoding="UTF-8"?>
        <model xmlns="http://schemas.microsoft.com/3dmanufacturing/core/2015/02" unit="millimeter">
          <metadata name="Designer">Cadel</metadata>
          <resources />
          <build />
          <metadata name="CopyRight">[]</metadata>
          <metadata name="DesignModelId">US273db9fa6fc3b1</metadata>
          <metadata name="DesignProfileId">823307567</metadata>
        </model>
        """
        let placeholderProv = DownloadProvenanceService.extractProvenance(from3MFModelHeader: placeholderXML)
        #expect(placeholderProv.sourceURL == nil)
        #expect(placeholderProv.designer == "Cadel")
        #expect(placeholderProv.license == nil)

        // 3. Manual refresh repairs corrupted cross-site provenance (e.g. stale Thingiverse URL/designer on a MakerWorld file)
        let repaired = DownloadProvenanceService.resolveManualRefresh(
            currentSourceURL: "https://www.thingiverse.com/thing:932461",
            currentDesigner: "CreativeTools",
            currentLicense: nil,
            refreshed: DownloadProvenance(
                sourceURL: "https://makerworld.com/",
                designer: "Cadel",
                license: "Standard Digital File License"
            )
        )
        #expect(repaired.didChange == true)
        #expect(repaired.sourceURL == "https://makerworld.com/")
        #expect(repaired.designer == "Cadel")
        #expect(repaired.license == "Standard Digital File License")

        // 4. Manual refresh does NOT downgrade a specific URL on the same site back to a bare homepage
        let preserved = DownloadProvenanceService.resolveManualRefresh(
            currentSourceURL: "https://makerworld.com/en/models/123456-lich-king",
            currentDesigner: "Cadel",
            currentLicense: "Standard Digital File License",
            refreshed: DownloadProvenance(
                sourceURL: "https://makerworld.com/",
                designer: "Cadel",
                license: "Standard Digital File License"
            )
        )
        #expect(preserved.didChange == false)
        #expect(preserved.sourceURL == "https://makerworld.com/en/models/123456-lich-king")
    }

    // MARK: - Model & Group Deletion

    @Test("ModelDeletionRequest formats Move to Trash confirmation copy accurately for single, group, multi-select, and missing files")
    @MainActor
    func modelDeletionRequestCopyAndDeduplication() throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let existingA = dir.appendingPathComponent("Dragon_Head.stl")
        let existingB = dir.appendingPathComponent("Dragon_Wings.stl")
        let missingC = dir.appendingPathComponent("Dragon_Tail.stl")
        try Data(repeating: 1, count: 1024).write(to: existingA)
        try Data(repeating: 2, count: 2048).write(to: existingB)

        let itemA = makeTestItem(path: existingA.path, fileSize: 1024)
        let itemB = makeTestItem(path: existingB.path, fileSize: 2048)
        let itemMissing = makeTestItem(path: missingC.path, fileSize: 512)

        func rendered(_ resource: LocalizedStringResource) -> String {
            String(AttributedString(localized: resource).characters)
        }

        // Empty selection returns nil; single-item selection normalizes to .single
        #expect(ModelDeletionRequest.items([]) == nil)
        let singleReq = try #require(ModelDeletionRequest.items([itemA, itemA]))
        #expect(singleReq.scope == .single)
        #expect(singleReq.itemCount == 1)
        #expect(singleReq.existingOnDiskCount == 1)
        #expect(rendered(singleReq.alertTitle) == "Delete “Dragon_Head”?")
        #expect(rendered(singleReq.confirmButtonTitle) == "Move to Trash")
        #expect(rendered(singleReq.alertMessage).contains("Dragon_Head.stl"))
        #expect(rendered(singleReq.alertMessage).contains("moved to the Trash"))

        // Single missing file removes the orphaned entry
        let missingSingle = ModelDeletionRequest.single(itemMissing)
        #expect(missingSingle.existingOnDiskCount == 0)
        #expect(rendered(missingSingle.confirmButtonTitle) == "Remove Missing Entry")
        #expect(rendered(missingSingle.alertMessage).contains("already missing on disk"))

        // Group with all files present on disk
        let fullGroup = ModelGroup(
            id: "folder:\(dir.path)",
            title: "Red Dragon",
            items: [itemA, itemB],
            primaryItem: itemA,
            reason: .projectFolder
        )
        let fullGroupReq = try #require(ModelDeletionRequest.group(fullGroup))
        #expect(fullGroupReq.scope == .group(title: "Red Dragon"))
        #expect(fullGroupReq.itemCount == 2)
        #expect(fullGroupReq.existingOnDiskCount == 2)
        #expect(rendered(fullGroupReq.alertTitle) == "Delete Group “Red Dragon” (2 Models)?")
        #expect(rendered(fullGroupReq.confirmButtonTitle) == "Move 2 Files to Trash")
        #expect(rendered(fullGroupReq.alertMessage).contains("moved to the Trash"))

        // Group with mixed existing and missing files
        let partialGroupReq = try #require(
            ModelDeletionRequest.group(title: "Red Dragon", items: [itemA, itemB, itemMissing, itemA])
        )
        #expect(partialGroupReq.itemCount == 3)
        #expect(partialGroupReq.existingOnDiskCount == 2)
        #expect(rendered(partialGroupReq.confirmButtonTitle) == "Move 2 Existing Files to Trash")
        #expect(rendered(partialGroupReq.alertMessage).contains("2 of 3 model files"))

        // Multiple selection
        let multiReq = try #require(ModelDeletionRequest.items([itemA, itemB]))
        #expect(multiReq.scope == .multiple)
        #expect(rendered(multiReq.alertTitle) == "Delete 2 Models?")
        #expect(rendered(multiReq.confirmButtonTitle) == "Move 2 Files to Trash")
    }

    @Test("ModelDeletionService moves files to Trash, handles missing files, and preserves library records on trash failure")
    @MainActor
    func modelDeletionMoveToTrashAndPartialFailure() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let fakeTrash = dir.appendingPathComponent("FakeTrash", isDirectory: true)
        try FileManager.default.createDirectory(at: fakeTrash, withIntermediateDirectories: true)

        let okFile = dir.appendingPathComponent("Castle_Base.stl")
        let failFile = dir.appendingPathComponent("Castle_Locked.stl")
        let missingFile = dir.appendingPathComponent("Castle_Gone.stl")
        let untouchedFile = dir.appendingPathComponent("Other_Model.stl")
        try Data("ok".utf8).write(to: okFile)
        try Data("locked".utf8).write(to: failFile)
        try Data("keep".utf8).write(to: untouchedFile)

        let schema = Schema([PrintFileItem.self, PrintCategory.self, WatchedFolder.self])
        let container = try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
        )
        let ctx = container.mainContext

        let okItem = makeTestItem(path: okFile.path, fileSize: 2)
        let failItem = makeTestItem(path: failFile.path, fileSize: 6)
        let missingItem = makeTestItem(path: missingFile.path, fileSize: 4)
        let untouchedItem = makeTestItem(path: untouchedFile.path, fileSize: 4)
        ctx.insert(okItem)
        ctx.insert(failItem)
        ctx.insert(missingItem)
        ctx.insert(untouchedItem)
        try ctx.save()

        struct SimulatedTrashError: LocalizedError {
            var errorDescription: String? { "Permission denied" }
        }

        let failPath = failFile.path
        let trashDirPath = fakeTrash.path
        let request = try #require(
            ModelDeletionRequest.group(title: "Castle", items: [okItem, failItem, missingItem])
        )
        let result = await ModelDeletionService.delete(
            request,
            context: ctx
        ) { url in
            if url.path == failPath {
                throw SimulatedTrashError()
            }
            let destination = URL(fileURLWithPath: trashDirPath).appendingPathComponent(url.lastPathComponent)
            try FileManager.default.moveItem(at: url, to: destination)
        }

        #expect(result.hasFailures == true)
        #expect(result.trashedFileCount == 1)
        #expect(result.alreadyMissingFileCount == 1)
        #expect(result.deletedPaths == Set([okFile.path, missingFile.path]))
        #expect(result.failures.count == 1)
        #expect(result.failures.first?.fileName == "Castle_Locked.stl")
        #expect(String(AttributedString(localized: result.statusSummary).characters) == "Deleted 2 models; 1 file could not be moved to Trash.")
        let failureMessage = try #require(result.failureAlertMessage)
        let renderedFailureMessage = String(AttributedString(localized: failureMessage).characters)
        #expect(renderedFailureMessage.contains("Castle_Locked.stl"))
        #expect(renderedFailureMessage.contains("Permission denied"))

        // okFile was moved to fakeTrash; failFile and untouchedFile remain on disk
        #expect(FileManager.default.fileExists(atPath: okFile.path) == false)
        #expect(FileManager.default.fileExists(atPath: fakeTrash.appendingPathComponent("Castle_Base.stl").path) == true)
        #expect(FileManager.default.fileExists(atPath: failFile.path) == true)
        #expect(FileManager.default.fileExists(atPath: untouchedFile.path) == true)

        // Failed item stays in SwiftData so it is not silently orphaned; succeeded & missing items are deleted
        let remainingPaths = Set(try ctx.fetch(FetchDescriptor<PrintFileItem>()).map(\.filePath))
        #expect(remainingPaths == Set([failFile.path, untouchedFile.path]))
    }

    // MARK: - Canonical macOS Browser Selection & Spatial Navigation

    @Test("BrowserSelectionLogic supports Shift+Click ranges, Cmd+Click toggles across groups, 2D arrow navigation, and Select All")
    func browserSelectionAndKeyboardNavigation() {
        let entries: [VisibleBrowserEntry] = [
            .single(filePath: "/models/a.stl"),
            .group(id: "g1", itemPaths: ["/models/g1_a.stl", "/models/g1_b.stl"], primaryItemPath: "/models/g1_a.stl"),
            .single(filePath: "/models/c.stl"),
            .single(filePath: "/models/d.stl"),
            .single(filePath: "/models/e.stl")
        ]

        // 1. Empty selection has no implicit focused index
        let empty = BrowserSelectionState()
        #expect(empty.isEmpty == true)
        #expect(BrowserSelectionLogic.focusedEntryIndex(in: entries, state: empty) == nil)

        // 2. Plain click selects single entry and sets anchor
        let s0 = BrowserSelectionLogic.select(entryIndex: 0, in: entries, current: empty, isCommand: false, isShift: false)
        #expect(s0.selectedItemPaths == ["/models/a.stl"])
        #expect(s0.primarySelectedPath == "/models/a.stl")
        #expect(s0.anchorEntryID == "single:/models/a.stl")
        #expect(s0.selectedGroupID == nil)

        // 3. Shift+Click from index 0 to index 2 expands group members in range while preserving anchor at 0
        let range = BrowserSelectionLogic.select(entryIndex: 2, in: entries, current: s0, isCommand: false, isShift: true)
        #expect(range.selectedItemPaths == ["/models/a.stl", "/models/g1_a.stl", "/models/g1_b.stl", "/models/c.stl"])
        #expect(range.primarySelectedPath == "/models/c.stl")
        #expect(range.anchorEntryID == "single:/models/a.stl")
        #expect(range.selectedGroupID == nil)

        // 4. Cmd+Click toggles an item in/out cleanly
        let toggledIn = BrowserSelectionLogic.select(entryIndex: 4, in: entries, current: s0, isCommand: true, isShift: false)
        #expect(toggledIn.selectedItemPaths == ["/models/a.stl", "/models/e.stl"])
        #expect(toggledIn.primarySelectedPath == "/models/e.stl")

        let toggledOut = BrowserSelectionLogic.select(entryIndex: 4, in: entries, current: toggledIn, isCommand: true, isShift: false)
        #expect(toggledOut.selectedItemPaths == ["/models/a.stl"])
        #expect(toggledOut.primarySelectedPath == "/models/a.stl")

        // 5. 2D Grid arrow movement with 3 columns (row 0: 0,1,2; row 1: 3,4)
        let downFrom0 = BrowserSelectionLogic.move(direction: .down, in: entries, current: s0, columnCount: 3, extendSelection: false)
        #expect(downFrom0?.targetEntryID == "single:/models/d.stl")
        #expect(downFrom0?.targetIndex == 3)
        #expect(downFrom0?.state.selectedItemPaths == ["/models/d.stl"])

        // Down from index 2 (col 2, row 0) clamps to last item (index 4) on partial bottom row
        let s2 = BrowserSelectionLogic.select(entryIndex: 2, in: entries, current: empty, isCommand: false, isShift: false)
        let downFrom2 = BrowserSelectionLogic.move(direction: .down, in: entries, current: s2, columnCount: 3, extendSelection: false)
        #expect(downFrom2?.targetEntryID == "single:/models/e.stl")

        // Up from top row stays on top row (Finder Icon View convention)
        let upFrom2 = BrowserSelectionLogic.move(direction: .up, in: entries, current: s2, columnCount: 3, extendSelection: false)
        #expect(upFrom2?.targetEntryID == "single:/models/c.stl")

        // Shift+Right extends selection from anchor
        let shiftRight = BrowserSelectionLogic.move(direction: .right, in: entries, current: s0, columnCount: 3, extendSelection: true)
        #expect(shiftRight?.targetEntryID == "g1")
        #expect(shiftRight?.state.selectedItemPaths == ["/models/a.stl", "/models/g1_a.stl", "/models/g1_b.stl"])

        // 6. Select All selects all visible item paths
        let all = BrowserSelectionLogic.selectAll(in: entries)
        #expect(all.selectedItemPaths.count == 6)
        #expect(all.selectedGroupID == nil)

        // 7. Adaptive grid column count matches LazyVGrid(minimum: 205, spacing: 14, padding: 14)
        #expect(BrowserSelectionLogic.gridColumnCount(containerWidth: 480) == 2)
        #expect(BrowserSelectionLogic.gridColumnCount(containerWidth: 700) == 3)
        #expect(BrowserSelectionLogic.gridColumnCount(containerWidth: 920) == 4)
        #expect(BrowserSelectionLogic.gridColumnCount(containerWidth: 200) == 1)

        // 8. Minimal scroll target calculation keeps visible rows stationary and scrolls off-screen rows into view
        // 10 rows of 212pt cards + 14pt spacing + 28pt vertical padding = 2274pt content height
        let metricsAtTop = GridScrollMetrics(visibleTop: 0, viewportHeight: 500, contentHeight: 2274)
        #expect(BrowserSelectionLogic.targetScrollY(forIndex: 0, totalCount: 30, columnCount: 3, metrics: metricsAtTop) == nil)
        #expect(BrowserSelectionLogic.targetScrollY(forIndex: 4, totalCount: 30, columnCount: 3, metrics: metricsAtTop) == nil)
        let scrollDown = BrowserSelectionLogic.targetScrollY(forIndex: 9, totalCount: 30, columnCount: 3, metrics: metricsAtTop)
        #expect(scrollDown != nil && scrollDown! > 0)

        let metricsScrolledDown = GridScrollMetrics(visibleTop: 800, viewportHeight: 500, contentHeight: 2274)
        let scrollUp = BrowserSelectionLogic.targetScrollY(forIndex: 0, totalCount: 30, columnCount: 3, metrics: metricsScrolledDown)
        #expect(scrollUp == 0)
    }

    @Test("BrowserFocusResponderNSView retains first responder, handles selectAll validation, and resigns cleanly")
    @MainActor
    func browserFocusResponderLifecycle() async {
        let window = NSWindow(
            contentRect: NSRect(x: -10_000, y: -10_000, width: 400, height: 300),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let responder = BrowserFocusResponderNSView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let textField = NSTextField(frame: NSRect(x: 10, y: 10, width: 100, height: 24))
        container.addSubview(responder)
        container.addSubview(textField)
        window.contentView = container

        var focusEvents: [Bool] = []
        var selectAllCount = 0
        responder.canSelectAll = true
        responder.onFocusChange = { focusEvents.append($0) }
        responder.onSelectAll = { selectAllCount += 1 }

        // Hit-testing passes through so mouse clicks reach cards underneath
        #expect(responder.hitTest(NSPoint(x: 20, y: 20)) == nil)

        // Making first responder succeeds and reports focused = true
        #expect(window.makeFirstResponder(responder) == true)
        #expect(window.firstResponder === responder)
        #expect(focusEvents == [true])

        // Native Edit > Select All routes directly to responder
        responder.selectAll(nil)
        #expect(selectAllCount == 1)

        // Focusing another control resigns responder and reports focused = false
        #expect(window.makeFirstResponder(textField) == true)
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(20))
        #expect(focusEvents == [true, false])

        window.close()
    }

    @Test("MainWindowCommandState validates menu actions and formats dynamic labels for single, multi-select, group, and modal states")
    func mainWindowCommandValidationAndLabels() {
        // 1. Nothing selected disables selection-dependent commands
        var state = MainWindowCommandState(defaultSlicerName: "UltiMaker Cura")
        #expect(state.canSendToSlicer == false)
        #expect(state.canDeleteSelected == false)
        #expect(state.canOpenPreview == false)
        #expect(state.canRunAICategorize == false)
        #expect(state.inspectorToggleMenuTitle == "Hide Inspector")

        // 2. Single item selected enables actions with standard singular copy
        state.hasItems = true
        state.selectedItemCount = 1
        state.canExpandPreview = true
        #expect(state.canSendToSlicer == true)
        #expect(state.canDeleteSelected == true)
        #expect(state.canOpenPreview == true)
        #expect(state.canRunAICategorize == true)
        #expect(state.sendToSlicerMenuTitle == "Send Selected to UltiMaker Cura")
        #expect(state.deleteMenuTitle == "Delete Selected…")

        // 3. Multi-selection updates labels with count
        state.selectedItemCount = 4
        #expect(state.sendToSlicerMenuTitle == "Send 4 Models to UltiMaker Cura")
        #expect(state.deleteMenuTitle == "Delete 4 Models…")

        // 4. Group selection updates labels for group parts
        state.selectedItemCount = 1
        state.selectedGroupPartCount = 13
        #expect(state.sendToSlicerMenuTitle == "Send All 13 Parts to UltiMaker Cura")
        #expect(state.deleteMenuTitle == "Delete Group (13 Models)…")

        // 5. Active modal disables destructive/model menu actions
        state.hasActiveModal = true
        #expect(state.canSendToSlicer == false)
        #expect(state.canDeleteSelected == false)
        #expect(state.canOpenPreview == false)
        #expect(state.canRunAICategorize == false)

        // 6. Inspector hidden updates View menu title
        state.showInspector = false
        #expect(state.inspectorToggleMenuTitle == "Show Inspector")
    }

    // MARK: - Idiomatic macOS Sidebar Icons

    @Test("Sidebar SF Symbols are valid macOS system symbols and use idiomatic outlined variants")
    func sidebarSymbolsAreValidAndOutlined() {
        let librarySymbols = ["cube", "heart", "questionmark.folder", "paperplane", "tag", "plus"]
        let formatSymbols = PrintFileFormat.allCases.map(\.systemImage)
        let statusSymbols = PrintStatus.allCases.map(\.systemImage)
        let seedCategorySymbols = PrintCategory.defaultSeeds.map(\.icon)
        let pickerCategorySymbols = SidebarIconSupport.categoryIconChoices

        let allSymbols = librarySymbols
            + formatSymbols
            + statusSymbols
            + seedCategorySymbols
            + pickerCategorySymbols
            + [SidebarIconSupport.defaultCategorySymbol]

        for symbol in allSymbols {
            #expect(SidebarIconSupport.isValidSystemSymbol(symbol), "Expected valid SF Symbol: \(symbol)")
            #expect(!symbol.hasSuffix(".fill"), "Sidebar symbol should be outlined, not .fill: \(symbol)")
            #expect(!symbol.hasSuffix(".filled"), "Sidebar symbol should be outlined, not .filled: \(symbol)")
        }

        // STL and 3MF formats have distinct icons
        #expect(Set(formatSymbols).count == PrintFileFormat.allCases.count)
    }

    @Test("SidebarIconSupport normalizes legacy filled category symbols to outlined macOS equivalents")
    func sidebarCategorySymbolNormalization() {
        #expect(SidebarIconSupport.normalizedCategorySymbol("gearshape.2.fill") == "gearshape.2")
        #expect(SidebarIconSupport.normalizedCategorySymbol("square.grid.3x3.topleft.filled") == "square.grid.3x3")
        #expect(SidebarIconSupport.normalizedCategorySymbol("house.fill") == "house")
        #expect(SidebarIconSupport.normalizedCategorySymbol("theatermasks.fill") == "theatermasks")
        #expect(SidebarIconSupport.normalizedCategorySymbol("ruler.fill") == "ruler")
        #expect(SidebarIconSupport.normalizedCategorySymbol("cube.box.fill") == "cube.box")
        #expect(SidebarIconSupport.normalizedCategorySymbol("wrench.and.screwdriver.fill") == "wrench.and.screwdriver")
        #expect(SidebarIconSupport.normalizedCategorySymbol("gamecontroller.fill") == "gamecontroller")
        #expect(SidebarIconSupport.normalizedCategorySymbol("cpu.fill") == "cpu")
        #expect(SidebarIconSupport.normalizedCategorySymbol("keyboard.fill") == "keyboard")
        #expect(SidebarIconSupport.normalizedCategorySymbol("mountain.2.fill") == "mountain.2")
        #expect(SidebarIconSupport.normalizedCategorySymbol("figure.stand") == "figure.stand")
        #expect(SidebarIconSupport.normalizedCategorySymbol("sparkles") == "sparkles")
        #expect(SidebarIconSupport.normalizedCategorySymbol("   ") == SidebarIconSupport.defaultCategorySymbol)
        #expect(SidebarIconSupport.normalizedCategorySymbol("not.a.real.symbol.name") == SidebarIconSupport.defaultCategorySymbol)
    }

    @Test("SidebarIconSupport resolves Finder-idiomatic SF Symbols for standard macOS watched folders")
    func sidebarWatchedFolderSymbolsMatchFinder() {
        let standard = SidebarIconSupport.StandardFolderPaths(
            home: "/Users/tester",
            desktop: "/Users/tester/Desktop",
            documents: "/Users/tester/Documents",
            downloads: "/Users/tester/Downloads",
            movies: "/Users/tester/Movies",
            music: "/Users/tester/Music",
            pictures: "/Users/tester/Pictures",
            iCloudDrive: "/Users/tester/Library/Mobile Documents/com~apple~CloudDocs"
        )

        let cases: [(path: String, expected: String)] = [
            ("/Users/tester/Downloads", "arrow.down.circle"),
            ("/Users/tester/Downloads/", "arrow.down.circle"),
            ("/Users/tester/Documents", "doc"),
            ("/Users/tester/Desktop", "menubar.dock.rectangle"),
            ("/Users/tester", "house"),
            ("/Users/tester/Library/Mobile Documents/com~apple~CloudDocs", "icloud"),
            ("/Users/tester/Movies", "film"),
            ("/Users/tester/Music", "music.note"),
            ("/Users/tester/Pictures", "photo"),
            ("/Users/tester/3D Prints", "folder")
        ]

        for entry in cases {
            let symbol = SidebarIconSupport.watchedFolderSymbol(for: entry.path, standardFolders: standard)
            #expect(symbol == entry.expected)
            #expect(SidebarIconSupport.isValidSystemSymbol(symbol), "Expected valid SF Symbol: \(symbol)")
        }
    }

    @Test("SidebarIconSupport category icon catalog is rich, deduplicated, searchable, and supports custom SF Symbols and color presets")
    func sidebarCategoryCatalogSearchAndColors() {
        let allChoices = SidebarIconSupport.categoryIconChoices
        #expect(allChoices.count >= 60)
        #expect(Set(allChoices).count == allChoices.count)

        // Keyword and label filtering
        let gridMatches = SidebarIconSupport.filteredIconGroups(matching: "gridfinity")
            .flatMap { $0.icons.map(\.symbolName) }
        #expect(gridMatches.contains("square.grid.3x3"))

        let keycapMatches = SidebarIconSupport.filteredIconGroups(matching: "keycap")
            .flatMap { $0.icons.map(\.symbolName) }
        #expect(keycapMatches.contains("keyboard"))

        let planterMatches = SidebarIconSupport.filteredIconGroups(matching: "planter")
            .flatMap { $0.icons.map(\.symbolName) }
        #expect(planterMatches.contains("leaf"))

        // Direct custom SF Symbol lookup
        #expect(SidebarIconSupport.customSymbolCandidate(for: "atom") == "atom")
        #expect(SidebarIconSupport.customSymbolCandidate(for: "bell.fill") == "bell")
        #expect(SidebarIconSupport.customSymbolCandidate(for: "cube.box") == nil) // already curated
        #expect(SidebarIconSupport.customSymbolCandidate(for: "not.a.real.symbol") == nil)

        // Color presets round-trip cleanly through hex
        #expect(SidebarIconSupport.categoryColorPresets.count >= 10)
        for preset in SidebarIconSupport.categoryColorPresets {
            #expect(preset.color.toHex().uppercased() == preset.hex.uppercased())
        }

        // Wide-gamut Display P3 colors clamp cleanly to valid 6-digit sRGB hex
        let vividP3 = Color(.displayP3, red: 1.0, green: 0.2, blue: 0.0, opacity: 1.0)
        let vividHex = vividP3.toHex()
        #expect(vividHex.count == 7 && vividHex.hasPrefix("#"))
        #expect(Color(hex: vividHex) != nil)

        // Default categories use no custom color override so they match non-category sidebar icons
        for seed in PrintCategory.defaultSeeds {
            #expect(seed.hex == PrintCategory.defaultColorHex)
            let cat = PrintCategory(name: seed.name, iconName: seed.icon, colorHex: seed.hex)
            #expect(cat.customColor == nil)
        }
        let freshCategory = PrintCategory(name: "Custom")
        #expect(freshCategory.customColor == nil)
        let tintedCategory = PrintCategory(name: "Orange", colorHex: "#F97316")
        #expect(tintedCategory.customColor != nil)
    }

    // MARK: - Group Folder Refresh & Incremental Additions

    @Test("ModelGroupingService updates multi-level and archive project groups when files are added to root or new subfolders")
    @MainActor
    func groupingUpdatesWhenFilesAddedToProjectRootOrSubfolder() throws {
        let watched = ["/Users/tester/Desktop/models"]
        let minisCat = PrintCategory(name: "Miniatures & Figurines", sortOrder: 0)
        let funcCat = PrintCategory(name: "Functional Parts", sortOrder: 1)

        // 1. Multi-level Pass A2 project (`Castle/Walls`, `Castle/Towers`) gets a new file directly in `Castle/`
        let castleBefore = [
            makeTestItem(path: "/Users/tester/Desktop/models/Tabletop_Collection/Castle/Walls/castle_wall.stl", category: minisCat),
            makeTestItem(path: "/Users/tester/Desktop/models/Tabletop_Collection/Castle/Towers/castle_tower.stl", category: minisCat)
        ]
        let castleEntriesBefore = ModelGroupingService.groupItems(castleBefore, watchedFolderPaths: watched)
        let castleGroupBefore = try #require(castleEntriesBefore.compactMap { if case .group(let g) = $0 { return g } else { return nil } }.first)
        #expect(castleGroupBefore.items.count == 2)

        let castleAdded = makeTestItem(path: "/Users/tester/Desktop/models/Tabletop_Collection/Castle/castle_gate.stl", category: minisCat)
        let castleEntriesAfter = ModelGroupingService.groupItems(castleBefore + [castleAdded], watchedFolderPaths: watched)
        let castleGroupsAfter = castleEntriesAfter.compactMap { if case .group(let g) = $0 { return g } else { return nil } }
        #expect(castleEntriesAfter.count == 1)
        #expect(castleGroupsAfter.first?.id == castleGroupBefore.id)
        #expect(castleGroupsAfter.first?.items.count == 3)

        // 2. Multi-level Pass B project (`IronMan_Mark85/Armor`, `Helmet`) gets a new file directly in `IronMan_Mark85/`
        let ironManBefore = [
            makeTestItem(path: "/Users/tester/Desktop/models/IronMan_Mark85/Armor/Upper/Chest.stl", category: minisCat),
            makeTestItem(path: "/Users/tester/Desktop/models/IronMan_Mark85/Armor/Lower/Pelvis.stl", category: minisCat),
            makeTestItem(path: "/Users/tester/Desktop/models/IronMan_Mark85/Helmet/Faceplate.stl", category: minisCat),
            makeTestItem(path: "/Users/tester/Desktop/models/IronMan_Mark85/Helmet/Jaw.stl", category: minisCat)
        ]
        let ironManAdded = makeTestItem(path: "/Users/tester/Desktop/models/IronMan_Mark85/ironman_stand.stl", category: minisCat)
        let ironManEntriesAfter = ModelGroupingService.groupItems(ironManBefore + [ironManAdded], watchedFolderPaths: watched)
        let ironManGroupAfter = try #require(ironManEntriesAfter.compactMap { if case .group(let g) = $0 { return g } else { return nil } }.first)
        #expect(ironManEntriesAfter.count == 1)
        #expect(ironManGroupAfter.title == "IronMan Mark85")
        #expect(ironManGroupAfter.items.count == 5)

        // 3. Explicit wrapper project (`tinyengineer/gold/`, `black/`) gets a new file in root AND in a new custom subfolder
        let tinyBefore = [
            makeTestItem(path: "/Users/tester/Desktop/models/tinyengineer/gold/DeskPad.3mf", category: minisCat),
            makeTestItem(path: "/Users/tester/Desktop/models/tinyengineer/black/Chair.3mf", category: funcCat)
        ]
        let tinyRootAdd = makeTestItem(path: "/Users/tester/Desktop/models/tinyengineer/extra_base.3mf")
        let tinySubAdd = makeTestItem(path: "/Users/tester/Desktop/models/tinyengineer/bonus_parts/secret_mug.3mf")
        let tinyEntriesAfter = ModelGroupingService.groupItems(tinyBefore + [tinyRootAdd, tinySubAdd], watchedFolderPaths: watched)
        let tinyGroupAfter = try #require(tinyEntriesAfter.compactMap { if case .group(let g) = $0 { return g } else { return nil } }.first)
        #expect(tinyEntriesAfter.count == 1)
        #expect(tinyGroupAfter.title == "Tinyengineer")
        #expect(tinyGroupAfter.items.count == 4)
    }

    @Test("FileScannerService performFullScan discovers newly added files in selected group priority folders outside watched folders and updates group count")
    @MainActor
    func fullScanRefreshesSelectedGroupFolderContentsAndCount() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let projectDir = dir.appendingPathComponent("Tiny_Mech_123456", isDirectory: true)
        let filesSubdir = projectDir.appendingPathComponent("files", isDirectory: true)
        try FileManager.default.createDirectory(at: filesSubdir, withIntermediateDirectories: true)

        let boxTris = SampleMeshGenerator.makeBoxTriangles(min: .zero, max: SIMD3<Float>(10, 10, 10))
        let part1URL = filesSubdir.appendingPathComponent("mech_body.stl")
        let part2URL = filesSubdir.appendingPathComponent("mech_head.stl")
        #expect(SampleMeshGenerator.writeBinarySTL(triangles: boxTris, headerText: "Part 1", to: part1URL))
        #expect(SampleMeshGenerator.writeBinarySTL(triangles: boxTris, headerText: "Part 2", to: part2URL))

        let schema = Schema([PrintFileItem.self, PrintCategory.self, WatchedFolder.self])
        let container = try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
        )
        let ctx = container.mainContext
        let scanner = FileScannerService()

        // Initial import (note: `dir` is intentionally NOT added as a WatchedFolder)
        let initialAdded = await scanner.importURLs([projectDir], into: ctx)
        #expect(initialAdded == 2)

        let itemsBefore = try ctx.fetch(FetchDescriptor<PrintFileItem>())
        let entriesBefore = ModelGroupingService.groupItems(itemsBefore, watchedFolderPaths: [])
        let groupBefore = try #require(entriesBefore.compactMap { if case .group(let g) = $0 { return g } else { return nil } }.first)
        #expect(groupBefore.items.count == 2)
        #expect(groupBefore.containerFolderURL.standardizedFileURL.path == projectDir.standardizedFileURL.path)

        // Add two new files to the folder containing the selected group (one at root, one in a new custom subfolder)
        let part3URL = projectDir.appendingPathComponent("mech_shield.stl")
        let bonusDir = projectDir.appendingPathComponent("bonus_parts", isDirectory: true)
        try FileManager.default.createDirectory(at: bonusDir, withIntermediateDirectories: true)
        let part4URL = bonusDir.appendingPathComponent("mech_antenna.stl")
        #expect(SampleMeshGenerator.writeBinarySTL(triangles: boxTris, headerText: "Part 3", to: part3URL))
        #expect(SampleMeshGenerator.writeBinarySTL(triangles: boxTris, headerText: "Part 4", to: part4URL))

        // Refresh scan with selected group's containerFolderURL as priority folder (no Spotlight needed)
        await scanner.performFullScan(
            context: ctx,
            includeSpotlight: false,
            priorityFolders: [PriorityScanFolder(url: groupBefore.containerFolderURL, recursive: true)]
        )
        #expect(scanner.lastScanNewCount == 2)

        let itemsAfter = try ctx.fetch(FetchDescriptor<PrintFileItem>())
        #expect(itemsAfter.count == 4)

        let entriesAfter = ModelGroupingService.groupItems(itemsAfter, watchedFolderPaths: [])
        let groupAfter = try #require(entriesAfter.compactMap { if case .group(let g) = $0 { return g } else { return nil } }.first)
        #expect(groupAfter.id == groupBefore.id)
        #expect(groupAfter.items.count == 4)
        #expect(Set(groupAfter.items.map(\.fileName)) == Set(["mech_body.stl", "mech_head.stl", "mech_shield.stl", "mech_antenna.stl"]))
    }

    @Test("FileScannerService shallow priority scan refreshes shared-stem group folder without crawling nested unrelated subfolders")
    @MainActor
    func shallowPriorityScanRefreshesSharedStemGroupWithoutCrawlingSubfolders() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let boxTris = SampleMeshGenerator.makeBoxTriangles(min: .zero, max: SIMD3<Float>(10, 10, 10))
        let topURL = dir.appendingPathComponent("watchtower_top.stl")
        let baseURL = dir.appendingPathComponent("watchtower_base.stl")
        #expect(SampleMeshGenerator.writeBinarySTL(triangles: boxTris, headerText: "Top", to: topURL))
        #expect(SampleMeshGenerator.writeBinarySTL(triangles: boxTris, headerText: "Base", to: baseURL))

        let schema = Schema([PrintFileItem.self, PrintCategory.self, WatchedFolder.self])
        let container = try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
        )
        let ctx = container.mainContext
        let scanner = FileScannerService()

        _ = await scanner.importURLs([topURL, baseURL], into: ctx)
        let itemsBefore = try ctx.fetch(FetchDescriptor<PrintFileItem>())
        let entriesBefore = ModelGroupingService.groupItems(itemsBefore, watchedFolderPaths: [dir.path])
        let groupBefore = try #require(entriesBefore.compactMap { if case .group(let g) = $0 { return g } else { return nil } }.first)
        #expect(groupBefore.reason == .sharedStem)
        #expect(groupBefore.items.count == 2)

        // Add a new sibling part directly in the group's folder AND an unrelated file inside a deep subfolder
        let midURL = dir.appendingPathComponent("watchtower_mid.stl")
        let unrelatedSubdir = dir.appendingPathComponent("UnrelatedSubfolder", isDirectory: true)
        try FileManager.default.createDirectory(at: unrelatedSubdir, withIntermediateDirectories: true)
        let deepUnrelatedURL = unrelatedSubdir.appendingPathComponent("unrelated_deep.stl")
        #expect(SampleMeshGenerator.writeBinarySTL(triangles: boxTris, headerText: "Mid", to: midURL))
        #expect(SampleMeshGenerator.writeBinarySTL(triangles: boxTris, headerText: "Deep", to: deepUnrelatedURL))

        await scanner.performFullScan(
            context: ctx,
            includeSpotlight: false,
            priorityFolders: [PriorityScanFolder(url: groupBefore.containerFolderURL, recursive: false)]
        )

        let itemsAfter = try ctx.fetch(FetchDescriptor<PrintFileItem>())
        #expect(itemsAfter.count == 3)
        #expect(Set(itemsAfter.map(\.fileName)) == Set(["watchtower_top.stl", "watchtower_base.stl", "watchtower_mid.stl"]))

        let entriesAfter = ModelGroupingService.groupItems(itemsAfter, watchedFolderPaths: [dir.path])
        let groupAfter = try #require(entriesAfter.compactMap { if case .group(let g) = $0 { return g } else { return nil } }.first)
        #expect(groupAfter.id == groupBefore.id)
        #expect(groupAfter.items.count == 3)
    }

    // MARK: - Group Parts Print Status Summary & Sorting

    @Test("GroupPartsSortOrder sorts parts by print workflow, name, size, and preserves stable order within buckets")
    @MainActor
    func groupPartsSortOrderAndStatusSections() {
        let now = Date()
        func makePart(_ name: String, size: Int64, status: PrintStatus) -> PrintFileItem {
            let item = PrintFileItem(
                filePath: "/tmp/Tinyengineer/\(name).3mf",
                fileName: "\(name).3mf",
                fileExtension: "3mf",
                fileSize: size,
                dateModified: now
            )
            item.printStatus = status
            return item
        }

        let printedA = makePart("Belly", size: 161_000, status: .printed)
        let queuedB = makePart("Chair", size: 83_000, status: .queued)
        let unprintedC = makePart("Chest", size: 1_100_000, status: .unprinted)
        let failedD = makePart("BottomCover", size: 53_000, status: .failed)
        let unprintedE = makePart("BellyJoint", size: 279_000, status: .unprinted)
        let original = [printedA, queuedB, unprintedC, failedD, unprintedE]

        #expect(GroupPartsSortOrder.defaultOrder.sort(original).map(\.displayTitle) == [
            "Belly", "Chair", "Chest", "BottomCover", "BellyJoint"
        ])

        // Unprinted first preserves relative order inside each status bucket
        #expect(GroupPartsSortOrder.unprintedFirst.sort(original).map(\.displayTitle) == [
            "Chest", "BellyJoint", "BottomCover", "Chair", "Belly"
        ])
        let unprintedSections = GroupPartsSortOrder.unprintedFirst.statusSections(from: original)
        #expect(unprintedSections.map(\.status) == [.unprinted, .failed, .queued, .printed])
        #expect(unprintedSections[0].items.map(\.displayTitle) == ["Chest", "BellyJoint"])

        // Pending first puts In Queue, then Needs Fix, then Unprinted, then Printed
        #expect(GroupPartsSortOrder.pendingFirst.sort(original).map(\.displayTitle) == [
            "Chair", "BottomCover", "Chest", "BellyJoint", "Belly"
        ])
        let pendingSections = GroupPartsSortOrder.pendingFirst.statusSections(from: original)
        #expect(pendingSections.map(\.status) == [.queued, .failed, .unprinted, .printed])

        // Name (A-Z) and Size (Largest)
        #expect(GroupPartsSortOrder.name.sort(original).map(\.displayTitle) == [
            "Belly", "BellyJoint", "BottomCover", "Chair", "Chest"
        ])
        #expect(GroupPartsSortOrder.fileSizeDescending.sort(original).map(\.displayTitle) == [
            "Chest", "BellyJoint", "Belly", "Chair", "BottomCover"
        ])
    }

    @Test("GroupPrintStatusSummary aggregates counts, fractions, workflow rank, and table row sort rank")
    @MainActor
    func groupPrintStatusSummaryAndTableRowRank() {
        let now = Date()
        func makePart(_ name: String, status: PrintStatus) -> PrintFileItem {
            let item = PrintFileItem(
                filePath: "/tmp/Set/\(name).3mf",
                fileName: "\(name).3mf",
                fileExtension: "3mf",
                fileSize: 1000,
                dateModified: now
            )
            item.printStatus = status
            return item
        }

        let mixed = [
            makePart("Part1", status: .printed),
            makePart("Part2", status: .queued),
            makePart("Part3", status: .failed),
            makePart("Part4", status: .unprinted)
        ]
        let mixedSummary = GroupPrintStatusSummary(items: mixed)
        #expect(mixedSummary.totalCount == 4)
        #expect(mixedSummary.printedCount == 1)
        #expect(mixedSummary.queuedCount == 1)
        #expect(mixedSummary.failedCount == 1)
        #expect(mixedSummary.unprintedCount == 1)
        #expect(mixedSummary.hasAnyProgress == true)
        #expect(mixedSummary.isFullyPrinted == false)
        #expect(mixedSummary.remainingToSliceCount == 2)
        #expect(abs(mixedSummary.printedFraction - 0.25) < 0.001)
        #expect(abs(mixedSummary.queuedFraction - 0.25) < 0.001)
        #expect(abs(mixedSummary.failedFraction - 0.25) < 0.001)
        #expect(mixedSummary.dominantStatus == .printed)
        #expect(mixedSummary.compactLabel == "1/4 printed")
        #expect(mixedSummary.workflowSortRank == PrintStatus.unprinted.unprintedFirstRank)

        let allDone = [
            makePart("Done1", status: .printed),
            makePart("Done2", status: .printed)
        ]
        let doneSummary = GroupPrintStatusSummary(items: allDone)
        #expect(doneSummary.isFullyPrinted == true)
        #expect(doneSummary.compactLabel == "All printed")
        #expect(doneSummary.workflowSortRank == PrintStatus.printed.unprintedFirstRank)

        let doneGroup = ModelGroup(
            id: "folder:/tmp/Done",
            title: "Done",
            items: allDone,
            primaryItem: allDone[0],
            reason: .projectFolder
        )
        let queuedItem = makePart("QueuedOnly", status: .queued)
        #expect(BrowserTableRow.item(queuedItem).sortPrintStatusRank < BrowserTableRow.group(doneGroup).sortPrintStatusRank)
    }

    // MARK: - Refresh Pruning of Deleted Files (Issue #6)

    @Test("performFullScan and scanWatchedFolders automatically remove files deleted on disk and update groups")
    @MainActor
    func refreshScanPrunesDeletedModelFiles() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let watchedDir = dir.appendingPathComponent("Watched", isDirectory: true)
        let projectDir = watchedDir.appendingPathComponent("RobotSet", isDirectory: true)
        let outsideDir = dir.appendingPathComponent("ManualImports", isDirectory: true)
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outsideDir, withIntermediateDirectories: true)

        let boxTris = SampleMeshGenerator.makeBoxTriangles(min: .zero, max: SIMD3<Float>(10, 10, 10))
        let part1URL = projectDir.appendingPathComponent("robot_head.stl")
        let part2URL = projectDir.appendingPathComponent("robot_torso.stl")
        let part3URL = projectDir.appendingPathComponent("robot_arm.stl")
        let manualURL = outsideDir.appendingPathComponent("standalone_clip.stl")
        #expect(SampleMeshGenerator.writeBinarySTL(triangles: boxTris, headerText: "Head", to: part1URL))
        #expect(SampleMeshGenerator.writeBinarySTL(triangles: boxTris, headerText: "Torso", to: part2URL))
        #expect(SampleMeshGenerator.writeBinarySTL(triangles: boxTris, headerText: "Arm", to: part3URL))
        #expect(SampleMeshGenerator.writeBinarySTL(triangles: boxTris, headerText: "Clip", to: manualURL))

        let schema = Schema([PrintFileItem.self, PrintCategory.self, WatchedFolder.self])
        let container = try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
        )
        let ctx = container.mainContext
        ctx.insert(WatchedFolder(path: watchedDir.path, displayName: "Watched"))
        try ctx.save()

        let scanner = FileScannerService()
        await scanner.scanWatchedFolders(context: ctx)
        _ = await scanner.importURLs([manualURL], into: ctx)

        let initialItems = try ctx.fetch(FetchDescriptor<PrintFileItem>())
        #expect(initialItems.count == 4)

        // 1) Delete one file inside the watched folder and run scanWatchedFolders ("Scan Folder Now")
        try FileManager.default.removeItem(at: part3URL)
        scanner.lastScanRemovedPaths = []
        await scanner.scanWatchedFolders(context: ctx)
        #expect(scanner.lastScanRemovedCount == 1)
        #expect(scanner.lastScanRemovedPaths.allSatisfy { URL(fileURLWithPath: $0).lastPathComponent == "robot_arm.stl" })

        let afterWatchedScan = try ctx.fetch(FetchDescriptor<PrintFileItem>())
        #expect(Set(afterWatchedScan.map(\.fileName)) == Set(["robot_head.stl", "robot_torso.stl", "standalone_clip.stl"]))

        // 2) Delete another watched file AND the manually imported file outside watched folders, then run performFullScan
        try FileManager.default.removeItem(at: part2URL)
        try FileManager.default.removeItem(at: manualURL)

        await scanner.performFullScan(context: ctx, includeSpotlight: false)
        #expect(scanner.lastScanRemovedCount == 2)
        #expect(Set(scanner.lastScanRemovedPaths.map { URL(fileURLWithPath: $0).lastPathComponent }) == Set(["robot_torso.stl", "standalone_clip.stl"]))

        let afterFullScan = try ctx.fetch(FetchDescriptor<PrintFileItem>())
        #expect(afterFullScan.map(\.fileName) == ["robot_head.stl"])
    }

    @Test("shouldAutoPruneMissingFile guards iCloud placeholders, unmounted volumes, and unavailable watched roots")
    @MainActor
    func autoPruneSafetyGuards() async throws {
        let dir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let boxTris = SampleMeshGenerator.makeBoxTriangles(min: .zero, max: SIMD3<Float>(10, 10, 10))
        let existingURL = dir.appendingPathComponent("present.stl")
        #expect(SampleMeshGenerator.writeBinarySTL(triangles: boxTris, headerText: "Present", to: existingURL))

        // Present file must never be pruned
        #expect(FileScannerService.shouldAutoPruneMissingFile(at: existingURL.path) == false)

        // Deleted file in an existing local folder is safe to auto-prune
        let deletedURL = dir.appendingPathComponent("deleted.stl")
        #expect(FileScannerService.shouldAutoPruneMissingFile(at: deletedURL.path, watchedFolderPaths: [dir.path]) == true)

        // iCloud evicted placeholder (.<name>.icloud) must NOT be auto-pruned
        let evictedURL = dir.appendingPathComponent("cloud_model.3mf")
        let placeholderURL = dir.appendingPathComponent(".cloud_model.3mf.icloud")
        try Data("placeholder".utf8).write(to: placeholderURL)
        #expect(FileScannerService.shouldAutoPruneMissingFile(at: evictedURL.path, watchedFolderPaths: [dir.path]) == false)

        // Unmounted external volume under /Volumes/<Missing> must NOT be auto-pruned
        let unmountedPath = "/Volumes/PrintVault_Unmounted_\(UUID().uuidString)/Dragon.stl"
        #expect(FileScannerService.shouldAutoPruneMissingFile(at: unmountedPath) == false)

        // Missing watched folder root must NOT auto-prune its children during automatic refresh
        let missingRoot = dir.appendingPathComponent("DisconnectedRoot", isDirectory: true).path
        let childInMissingRoot = "\(missingRoot)/Bracket.stl"
        #expect(FileScannerService.shouldAutoPruneMissingFile(at: childInMissingRoot, watchedFolderPaths: [missingRoot]) == false)

        // Verify performFullScan preserves an item on an unmounted volume while pruning a truly deleted local file,
        // and manual pruneMissingFiles still removes all missing items when explicitly requested.
        let schema = Schema([PrintFileItem.self, PrintCategory.self, WatchedFolder.self])
        let container = try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)]
        )
        let ctx = container.mainContext
        let deletedItem = PrintFileItem(
            filePath: deletedURL.path,
            fileName: deletedURL.lastPathComponent,
            fileExtension: "stl",
            fileSize: 100,
            dateModified: Date()
        )
        let unmountedItem = PrintFileItem(
            filePath: unmountedPath,
            fileName: "Dragon.stl",
            fileExtension: "stl",
            fileSize: 100,
            dateModified: Date()
        )
        ctx.insert(deletedItem)
        ctx.insert(unmountedItem)
        try ctx.save()

        let scanner = FileScannerService()
        await scanner.performFullScan(context: ctx, includeSpotlight: false)
        let afterAutoPrune = try ctx.fetch(FetchDescriptor<PrintFileItem>())
        #expect(afterAutoPrune.map(\.filePath) == [unmountedPath])

        let manuallyRemoved = scanner.pruneMissingFiles(context: ctx)
        #expect(manuallyRemoved == 1)
        let afterManualPrune = try ctx.fetch(FetchDescriptor<PrintFileItem>())
        #expect(afterManualPrune.isEmpty)
    }
}
