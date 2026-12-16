import SwiftUI
import RealityKit

struct ContentView: View {
    @StateObject private var arManager = ARMeasureManager()
    @State private var slabThicknessMM: Double = 220 // Výchozí tloušťka desky v mm
    @State private var reservePercent: Double = 5    // Rezerva v %
    
    var netVolumeM3: Double {
        arManager.measuredAreaM2 * (slabThicknessMM / 1000.0)
    }
    
    var totalVolumeM3: Double {
        netVolumeM3 * (1.0 + reservePercent / 100.0)
    }
    
    var roundedHalfM3: Double {
        ceil(totalVolumeM3 * 2.0) / 2.0
    }
    
    var body: some View {
        ZStack(alignment: .bottom) {
            ARViewContainer(arManager: arManager)
                .ignoresSafeArea()
            
            // Horní stavový řádek
            VStack {
                HStack {
                    Circle()
                        .fill(arManager.planeDetected ? Color.green : Color.orange)
                        .frame(width: 10, height: 10)
                    Text(arManager.statusMessage)
                        .font(.caption)
                        .fontWeight(.medium)
                        .foregroundColor(.white)
                    Spacer()
                }
                .padding(10)
                .background(.ultraThinMaterial)
                .cornerRadius(12)
                .padding(.horizontal)
                .padding(.top, 8)
                
                Spacer()
            }
            
            // Středový zaměřovací kříž
            Image(systemName: "plus")
                .font(.title2)
                .foregroundColor(.yellow.opacity(0.85))
                .frame(maxHeight: .infinity)
            
            // Spodní ovládací a výpočetní panel
            VStack(spacing: 12) {
                // Výsledky měření
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("PLOCHA")
                            .font(.caption2)
                            .foregroundColor(.gray)
                        Text(String(format: "%.2f m²", arManager.measuredAreaM2))
                            .font(.title3).bold()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    
                    VStack(alignment: .leading, spacing: 2) {
                        Text("OBJEM + \(Int(reservePercent))% REZERVA")
                            .font(.caption2)
                            .foregroundColor(.orange)
                        Text(String(format: "%.2f m³", totalVolumeM3))
                            .font(.title2).bold()
                            .foregroundColor(.orange)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("OBJEDNAT")
                            .font(.caption2)
                            .foregroundColor(.green)
                        Text(String(format: "%.1f m³", roundedHalfM3))
                            .font(.title3).bold()
                            .foregroundColor(.green)
                    }
                }
                .padding(12)
                .background(Color.black.opacity(0.65))
                .cornerRadius(12)
                
                // Zadání výšky desky (tloušťky)
                VStack(spacing: 6) {
                    HStack {
                        Text("Tloušťka stropu (výška):")
                            .font(.subheadline)
                        Spacer()
                        Text("\(Int(slabThicknessMM)) mm")
                            .font(.headline)
                            .foregroundColor(.yellow)
                    }
                    
                    HStack(spacing: 8) {
                        ForEach([180, 200, 220, 250, 300], id: \.self) { thickness in
                            Button("\(thickness)") {
                                slabThicknessMM = Double(thickness)
                            }
                            .font(.caption).bold()
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity)
                            .background(Int(slabThicknessMM) == thickness ? Color.orange : Color.white.opacity(0.15))
                            .foregroundColor(.white)
                            .cornerRadius(8)
                        }
                    }
                }
                
                // Akční tlačítka
                HStack(spacing: 10) {
                    Button(action: {
                        arManager.autoDetectUnpouredArea()
                    }) {
                        Label("Auto-detekce", systemImage: "viewfinder")
                            .font(.subheadline).bold()
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(Color.blue)
                            .foregroundColor(.white)
                            .cornerRadius(10)
                    }
                    .disabled(!arManager.planeDetected || arManager.isAutoDetecting)
                    
                    Button(action: {
                        arManager.undoLastPoint()
                    }) {
                        Image(systemName: "arrow.uturn.backward")
                            .padding(12)
                            .background(Color.white.opacity(0.15))
                            .foregroundColor(.white)
                            .cornerRadius(10)
                    }
                    
                    Button(action: {
                        arManager.clearAll()
                    }) {
                        Image(systemName: "trash")
                            .padding(12)
                            .background(Color.red.opacity(0.3))
                            .foregroundColor(.red)
                            .cornerRadius(10)
                    }
                }
            }
            .padding()
            .background(.ultraThinMaterial)
            .cornerRadius(20)
            .padding(.horizontal, 10)
            .padding(.bottom, 8)
        }
    }
}

struct ARViewContainer: UIViewRepresentable {
    @ObservedObject var arManager: ARMeasureManager
    
    func makeUIView(context: Context) -> ARView {
        let arView = ARView(frame: .zero)
        arManager.setupARView(arView)
        
        let tapGesture = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        arView.addGestureRecognizer(tapGesture)
        return arView
    }
    
    func updateUIView(_ uiView: ARView, context: Context) {}
    
    func makeCoordinator() -> Coordinator {
        Coordinator(arManager: arManager)
    }
    
    class Coordinator: NSObject {
        var arManager: ARMeasureManager
        init(arManager: ARMeasureManager) { self.arManager = arManager }
        
        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            let location = gesture.location(in: gesture.view)
            Task { @MainActor in
                arManager.addPointAtScreenLocation(location)
            }
        }
    }
}
