import Foundation
import ARKit
import RealityKit
import Vision
import UIKit

@MainActor
class ARMeasureManager: NSObject, ObservableObject, ARSessionDelegate {
    @Published var planeDetected = false
    @Published var measuredAreaM2: Double = 0.0
    @Published var pointsCount: Int = 0
    @Published var statusMessage: String = "Namiř kameru na bednění stropu a lehce pohni telefonem..."
    @Published var isAutoDetecting = false
    
    weak var arView: ARView?
    private var worldPoints: [SIMD3<Float>] = []
    private var pointAnchors: [AnchorEntity] = []
    private var lineAnchors: [AnchorEntity] = []
    private var detectedPlaneY: Float?
    
    func setupARView(_ view: ARView) {
        self.arView = view
        view.session.delegate = self
        
        let config = ARWorldTrackingConfiguration()
        config.planeDetection = [.horizontal]
        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) {
            config.sceneReconstruction = .mesh
        }
        view.session.run(config)
    }
    
    nonisolated func session(_ session: ARSession, didAdd anchors: [ARAnchor]) {
        for anchor in anchors {
            if let planeAnchor = anchor as? ARPlaneAnchor, planeAnchor.alignment == .horizontal {
                Task { @MainActor in
                    self.planeDetected = true
                    self.detectedPlaneY = planeAnchor.transform.columns.3.y
                    if self.worldPoints.isEmpty {
                        self.statusMessage = "Rovina stropu zachycena. Klepni na 'Auto-detekce' nebo přidej rohy."
                    }
                }
            }
        }
    }
    
    func autoDetectUnpouredArea() {
        guard let arView = arView, let frame = arView.session.currentFrame else { return }
        isAutoDetecting = true
        statusMessage = "Analyzuji hranice betonu a bednění..."
        
        let pixelBuffer = frame.capturedImage
        let viewSize = arView.bounds.size
        
        Task.detached(priority: .userInitiated) {
            let request = VNDetectContoursRequest()
            request.contrastAdjustment = 2.2
            request.detectsDarkOnLight = true
            request.maximumImageDimension = 512
            
            let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .right, options: [:])
            try? handler.perform([request])
            
            guard let observation = request.results?.first as? VNContoursObservation else {
                await MainActor.run {
                    self.isAutoDetecting = false
                    self.statusMessage = "Nepodařilo se najít jasný obrys. Zkus lepší úhel nebo klepni na rohy."
                }
                return
            }
            
            var bestContour: VNContour?
            var maxArea: Float = 0
            
            for i in 0..<observation.contourCount {
                if let contour = try? observation.contour(at: i), contour.pointCount >= 4 {
                    let bbox = contour.boundingBox
                    let area = Float(bbox.width * bbox.height)
                    if area > 0.04 && area < 0.75 && area > maxArea {
                        maxArea = area
                        bestContour = contour
                    }
                }
            }
            
            await MainActor.run {
                self.isAutoDetecting = false
                guard let contour = bestContour else {
                    self.statusMessage = "Nejasná hranice betonu – klepni postupně na rohy pole."
                    return
                }
                
                self.clearAll()
                
                let approx = (try? contour.polygonApproximation(epsilon: 0.03)) ?? contour
                for point in approx.normalizedPoints {
                    let screenPt = CGPoint(
                        x: CGFloat(point.x) * viewSize.width,
                        y: (1.0 - CGFloat(point.y)) * viewSize.height
                    )
                    self.addPointAtScreenLocation(screenPt)
                }
                
                if self.worldPoints.count >= 3 {
                    self.statusMessage = "Automaticky zaměřeno (\(self.worldPoints.count) rohů). Můžeš body upravit nebo přidat další."
                } else {
                    self.statusMessage = "Nedostatek 3D bodů na rovině. Klepni na rohy ručně."
                }
            }
        }
    }
    
    func addPointAtScreenLocation(_ location: CGPoint) {
        guard let arView = arView else { return }
        
        let results = arView.raycast(from: location, allowing: .existingPlaneGeometry, alignment: .horizontal)
        let fallbackResults = results.isEmpty
            ? arView.raycast(from: location, allowing: .estimatedPlane, alignment: .horizontal)
            : results
        
        guard let hit = fallbackResults.first else {
            statusMessage = "Bod mimo zachycenou rovinu stropu – namiř blíže na bednění."
            return
        }
        
        let pos = SIMD3<Float>(
            hit.worldTransform.columns.3.x,
            hit.worldTransform.columns.3.y,
            hit.worldTransform.columns.3.z
        )
        
        worldPoints.append(pos)
        pointsCount = worldPoints.count
        placeMarker(at: pos)
        redrawPolygonLines()
        recalculateArea()
    }
    
    private func placeMarker(at position: SIMD3<Float>) {
        guard let arView = arView else { return }
        let mesh = MeshResource.generateSphere(radius: 0.018)
        let material = SimpleMaterial(color: .systemOrange, isMetallic: false)
        let entity = ModelEntity(mesh: mesh, materials: [material])
        
        let anchor = AnchorEntity(world: position)
        anchor.addChild(entity)
        arView.scene.addAnchor(anchor)
        pointAnchors.append(anchor)
    }
    
    private func redrawPolygonLines() {
        guard let arView = arView else { return }
        lineAnchors.forEach { arView.scene.removeAnchor($0) }
        lineAnchors.removeAll()
        
        guard worldPoints.count >= 2 else { return }
        
        for i in 0..<worldPoints.count {
            let start = worldPoints[i]
            let end = worldPoints[(i + 1) % worldPoints.count]
            if worldPoints.count == 2 && i == 1 { break }
            
            let distance = simd_distance(start, end)
            let midPoint = (start + end) / 2
            
            let mesh = MeshResource.generateBox(size: [0.008, 0.008, distance])
            let material = SimpleMaterial(color: .systemYellow, isMetallic: false)
            let lineEntity = ModelEntity(mesh: mesh, materials: [material])
            
            let anchor = AnchorEntity(world: midPoint)
            anchor.look(at: end, from: midPoint, relativeTo: nil)
            anchor.addChild(lineEntity)
            arView.scene.addAnchor(anchor)
            lineAnchors.append(anchor)
        }
    }
    
    private func recalculateArea() {
        guard worldPoints.count >= 3 else {
            measuredAreaM2 = 0.0
            return
        }
        
        var sum: Float = 0.0
        for i in 0..<worldPoints.count {
            let p1 = worldPoints[i]
            let p2 = worldPoints[(i + 1) % worldPoints.count]
            sum += (p1.x * p2.z) - (p2.x * p1.z)
        }
        measuredAreaM2 = Double(abs(sum)) / 2.0
    }
    
    func undoLastPoint() {
        guard !worldPoints.isEmpty, let arView = arView else { return }
        worldPoints.removeLast()
        if let lastAnchor = pointAnchors.popLast() {
            arView.scene.removeAnchor(lastAnchor)
        }
        pointsCount = worldPoints.count
        redrawPolygonLines()
        recalculateArea()
    }
    
    func clearAll() {
        guard let arView = arView else { return }
        worldPoints.removeAll()
        pointAnchors.forEach { arView.scene.removeAnchor($0) }
        lineAnchors.forEach { arView.scene.removeAnchor($0) }
        pointAnchors.removeAll()
        lineAnchors.removeAll()
        pointsCount = 0
        measuredAreaM2 = 0.0
    }
}
