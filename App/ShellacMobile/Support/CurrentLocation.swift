//
// CurrentLocation.swift
// Shellac
//
// Created on 2026-12-26.
// Copyright © 2026 Cloudmanic Labs, LLC. All rights reserved.
//

import Contacts
import CoreLocation

/// Finds where the phone is, one time, and says it in words that go in a message.
@MainActor
final class CurrentLocation: NSObject, @preconcurrency CLLocationManagerDelegate {
    /// Why there is no location, in words for the person.
    enum Failure: LocalizedError {
        case notAllowed
        case notFound

        var errorDescription: String? {
            switch self {
            case .notAllowed: "Shellac may not use your location. You can allow it in the Settings app."
            case .notFound: "Your location could not be found."
            }
        }
    }

    private let manager = CLLocationManager()
    private var waiting: CheckedContinuation<CLLocation, Error>?

    /// The address, the latitude and the longitude of the phone, as one line. The line has
    /// no address when none can be looked up, such as with no internet.
    func describe() async throws -> String {
        let location = try await find()
        // The person can allow only a rough location. A street would then be a wrong one.
        let exact = manager.accuracyAuthorization == .fullAccuracy
        let place = await address(of: location, exact: exact)
        let point = String(format: "%.5f, %.5f", location.coordinate.latitude, location.coordinate.longitude)
        let label = exact ? "My current location" : "My approximate location"
        return "\(label): " + (place.map { "\($0) (\(point))" } ?? point)
    }

    /// Waits for one location. The system asks the person for permission the first time.
    private func find() async throws -> CLLocation {
        try await withCheckedThrowingContinuation { continuation in
            waiting = continuation
            manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
            // The system reports the permission as soon as the delegate is set, which starts the search.
            manager.delegate = self
        }
    }

    /// The street address of a location, or only its town when the location is not exact.
    private func address(of location: CLLocation, exact: Bool) async -> String? {
        let geocoder = CLGeocoder()
        // On a bad connection the lookup can take very long, and the numbers alone are useful.
        let limit = Task {
            try await Task.sleep(for: .seconds(6))
            geocoder.cancelGeocode()
        }
        defer { limit.cancel() }
        guard let mark = try? await geocoder.reverseGeocodeLocation(location).first else { return nil }
        var parts: [String] = []
        if exact, let postal = mark.postalAddress {
            if let known = mark.areasOfInterest?.first { parts.append(known) }
            parts += CNPostalAddressFormatter.string(from: postal, style: .mailingAddress).components(separatedBy: "\n")
        } else {
            parts = [mark.locality, mark.administrativeArea, mark.country].compactMap { $0 }
        }
        parts.removeAll { $0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    /// Hands over the answer once. Later reports find nobody waiting.
    private func finish(_ result: Result<CLLocation, Error>) {
        waiting?.resume(with: result)
        waiting = nil
    }

    /// Asks for permission, looks for the location, or gives up, by what the person allows.
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard waiting != nil else { return }
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways: manager.requestLocation()
        default: finish(.failure(Failure.notAllowed))
        }
    }

    /// The system found the phone.
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        if let last = locations.last { finish(.success(last)) }
    }

    /// The system could not find the phone.
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        finish(.failure((error as? CLError)?.code == .denied ? Failure.notAllowed : Failure.notFound))
    }
}
