import CoreLocation

/// One-shot, coarse location. Returns nil on denial, error or timeout. Callers fall back to the preschool location.
@MainActor
final class LocationProvider: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<CLLocation?, Never>?
    /// Identifies the current request, so a stale timeout can't answer a newer one.
    private var requestID = 0

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    func currentLocation(timeout: Duration = .seconds(8)) async -> CLLocation? {
        switch manager.authorizationStatus {
        case .denied, .restricted: return nil
        case .notDetermined: manager.requestWhenInUseAuthorization()
        default: break
        }
        if continuation != nil { finish(nil) } // never leave an older caller hanging
        requestID &+= 1
        let id = requestID
        return await withCheckedContinuation { c in
            continuation = c
            manager.requestLocation()
            Task { [weak self] in
                try? await Task.sleep(for: timeout)
                guard let self, self.requestID == id else { return }
                self.finish(nil)
            }
        }
    }

    private func finish(_ l: CLLocation?) {
        continuation?.resume(returning: l)
        continuation = nil
    }

    nonisolated func locationManager(_ m: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        let l = locations.last
        Task { @MainActor in self.finish(l) }
    }

    nonisolated func locationManager(_ m: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.finish(nil) }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        let status = m.authorizationStatus
        Task { @MainActor in
            if status == .denied || status == .restricted { self.finish(nil) }
            else if status == .authorizedWhenInUse || status == .authorizedAlways { self.manager.requestLocation() }
        }
    }
}
