
import UIKit
import Flutter
import CoreMotion

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
    private var glassMotionChannel: FlutterEventChannel?
    private var glassMotionStream: GlassMotionStreamHandler?

    override func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
    ) -> Bool {

        return super.application(
            application,
            didFinishLaunchingWithOptions: launchOptions
        )
    }

    func didInitializeImplicitFlutterEngine(
        _ engineBridge: FlutterImplicitEngineBridge
    ) {
        GeneratedPluginRegistrant.register(
            with: engineBridge.pluginRegistry
        )

        glassMotionChannel?.setStreamHandler(nil)
        let stream = GlassMotionStreamHandler(
            appIsActive: UIApplication.shared.applicationState == .active
        )
        let channel = FlutterEventChannel(
            name: "kz.gradusy24.app/glass_motion",
            binaryMessenger: engineBridge.applicationRegistrar.messenger()
        )
        channel.setStreamHandler(stream)
        glassMotionStream = stream
        glassMotionChannel = channel
    }
}

/// Streams `[monotonicSeconds, ax, ay, az, gx, gy, gz]` as Float64 (g and rad/s,
/// natural portrait device axes, Android sign convention) at ~30 Hz while a Dart
/// listener exists and the app is active. Events stay local to the Flutter view.
final class GlassMotionStreamHandler: NSObject, FlutterStreamHandler {
    private static let interval: TimeInterval = 1.0 / 30.0
    private static let gyroStaleSeconds: TimeInterval = 0.25

    private let motion = CMMotionManager()
    private var sink: FlutterEventSink?
    private var appIsActive: Bool
    private var running = false
    private var observers: [NSObjectProtocol] = []

    init(appIsActive: Bool) {
        self.appIsActive = appIsActive
        super.init()
        let center = NotificationCenter.default
        observers = [
            center.addObserver(
                forName: UIApplication.didBecomeActiveNotification,
                object: nil, queue: .main
            ) { [weak self] _ in self?.setAppActive(true) },
            center.addObserver(
                forName: UIApplication.willResignActiveNotification,
                object: nil, queue: .main
            ) { [weak self] _ in self?.setAppActive(false) },
        ]
    }

    deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        stop()
    }

    func onListen(
        withArguments arguments: Any?,
        eventSink events: @escaping FlutterEventSink
    ) -> FlutterError? {
        sink = events
        update()
        return nil
    }

    func onCancel(withArguments arguments: Any?) -> FlutterError? {
        sink = nil
        update()
        return nil
    }

    private func setAppActive(_ active: Bool) {
        appIsActive = active
        update()
    }

    private func update() {
        let shouldRun = sink != nil && appIsActive && motion.isAccelerometerAvailable
        if shouldRun == running { return }
        running = shouldRun
        if shouldRun { start() } else { stop() }
    }

    private func start() {
        motion.accelerometerUpdateInterval = Self.interval
        if motion.isGyroAvailable {
            motion.gyroUpdateInterval = Self.interval
            motion.startGyroUpdates()
        }
        motion.startAccelerometerUpdates(to: .main) { [weak self] data, _ in
            if let data { self?.emit(data) }
        }
    }

    private func stop() {
        motion.stopAccelerometerUpdates()
        motion.stopGyroUpdates()
    }

    private func emit(_ data: CMAccelerometerData) {
        guard running, let sink else { return }
        let a = data.acceleration
        var gx = 0.0, gy = 0.0, gz = 0.0
        if let gyro = motion.gyroData,
           abs(data.timestamp - gyro.timestamp) <= Self.gyroStaleSeconds {
            gx = gyro.rotationRate.x
            gy = gyro.rotationRate.y
            gz = gyro.rotationRate.z
        }
        // CoreMotion reports +z up as -1 g at rest; Android reports +1 g.
        let values: [Double] = [data.timestamp, -a.x, -a.y, -a.z, gx, gy, gz]
        sink(FlutterStandardTypedData(float64: values.withUnsafeBytes { Data($0) }))
    }
}
