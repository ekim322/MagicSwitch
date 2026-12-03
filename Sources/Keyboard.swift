import Foundation
import IOBluetooth

/// Keep the user's keyboard choice even while the device is out of range.
final class Keyboard {
    private let bluetooth = DispatchQueue(label: "MagicSwitch.Bluetooth", qos: .userInitiated)
    private let defaults = UserDefaults.standard

    static func normalized(_ address: String) -> String {
        address.lowercased().replacingOccurrences(of: ":", with: "-")
    }

    var paired: [IOBluetoothDevice] {
        let devices = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] ?? []
        return devices.filter { $0.addressString != nil }
    }

    var selected: IOBluetoothDevice? {
        let devices = paired
        if let saved = defaults.string(forKey: "keyboard") {
            return devices.first { Self.normalized($0.addressString) == Self.normalized(saved) }
        }
        let keyboards = devices.filter {
            ($0.deviceClassMajor == kBluetoothDeviceClassMajorPeripheral &&
             $0.deviceClassMinor & UInt32(kBluetoothDeviceClassMinorPeripheral1Keyboard) != 0) ||
            ($0.name ?? "").localizedCaseInsensitiveContains("Magic Keyboard")
        }
        guard keyboards.count == 1, let only = keyboards.first else { return nil }
        choose(only.addressString)
        return only
    }

    func choose(_ address: String) {
        defaults.set(Self.normalized(address), forKey: "keyboard")
    }

    func changeConnection(to connected: Bool, done: @escaping (Bool) -> Void) {
        guard let device = selected else { done(false); return }
        bluetooth.async {
            if device.isConnected() != connected {
                if connected {
                    _ = device.openConnection(nil, withPageTimeout: 8192, authenticationRequired: true)
                } else {
                    _ = device.closeConnection()
                }
            }
            // The synchronous operation can finish before macOS updates connection state.
            for _ in 0..<10 where device.isConnected() != connected {
                Thread.sleep(forTimeInterval: 0.1)
            }
            let matches = device.isConnected() == connected
            DispatchQueue.main.async { done(matches) }
        }
    }
}
