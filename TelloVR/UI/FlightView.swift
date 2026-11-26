import SwiftUI

/// Main screen: live video (single or side-by-side VR), HUD overlay, settings panel.
struct FlightView: View {
    @EnvironmentObject private var model: AppModel
    @EnvironmentObject private var settings: AppSettings
    @State private var showSettings = false

    private var renderParams: RenderParams {
        RenderParams(vrMode: settings.vrMode,
                     eyeSpacing: Float(settings.eyeSpacing),
                     zoom: Float(settings.zoom),
                     distortion: settings.distortionEnabled,
                     k1: Float(settings.distortionK1),
                     k2: Float(settings.distortionK2))
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black

                VideoView(frameStore: model.frameStore, params: renderParams)

                if settings.vrMode {
                    let eyeWidth = geo.size.width / 2
                    let shift = CGFloat(settings.eyeSpacing) * eyeWidth / 2
                    HStack(spacing: 0) {
                        HUDView(compact: true)
                            .frame(width: eyeWidth)
                            .offset(x: -shift)
                        HUDView(compact: true)
                            .frame(width: eyeWidth)
                            .offset(x: shift)
                    }
                } else {
                    HUDView(compact: false)
                }

                controls(size: geo.size)

                if showSettings {
                    HStack(spacing: 0) {
                        Spacer(minLength: 0)
                        SettingsPanel(isPresented: $showSettings)
                            .frame(width: min(420, geo.size.width * 0.55))
                            .background(.ultraThinMaterial)
                    }
                    .transition(.move(edge: .trailing))
                }
            }
        }
        .ignoresSafeArea()
        .animation(.easeOut(duration: 0.2), value: showSettings)
    }

    @ViewBuilder
    private func controls(size: CGSize) -> some View {
        if settings.vrMode {
            // Tiny settings button between the eyes (you can't tap in a headset anyway).
            VStack {
                Spacer()
                Button { showSettings = true } label: {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 16))
                        .padding(10)
                        .background(.black.opacity(0.4), in: Circle())
                }
                .opacity(0.6)
                .padding(.bottom, 8)
            }
        } else {
            VStack {
                HStack {
                    Spacer()
                    Button { showSettings = true } label: {
                        Image(systemName: "gearshape.fill")
                            .font(.system(size: 20))
                            .padding(12)
                            .background(.black.opacity(0.45), in: Circle())
                    }
                }
                Spacer()
                HStack {
                    Button { model.toggleVR() } label: {
                        Label("VR", systemImage: "eyeglasses")
                            .font(.headline)
                            .padding(.horizontal, 14).padding(.vertical, 10)
                            .background(.black.opacity(0.45), in: Capsule())
                    }
                    Spacer()
                    if model.isFlying {
                        Button { model.land() } label: {
                            Text("LAND")
                                .font(.headline.weight(.heavy))
                                .padding(.horizontal, 22).padding(.vertical, 12)
                                .background(Color.red.opacity(0.85), in: Capsule())
                        }
                    }
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 44)
            .padding(.vertical, 20)
        }
    }
}
