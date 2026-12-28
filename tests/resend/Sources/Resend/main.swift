import CocoaMQTT
import Foundation

// Sends one command to the stand-in printer (printer.py), then stays open as the app does.
let qos: CocoaMQTTQoS = CommandLine.arguments[1] == "1" ? .qos1 : .qos0
let client = CocoaMQTT(clientID: "test-\(UUID().uuidString.prefix(8))", host: "127.0.0.1", port: 18883)
client.didConnectAck = { client, _ in
    client.publish("device/test/request", withString: "start", qos: qos, retained: false)
}
guard client.connect(timeout: 5) else { exit(2) }
RunLoop.main.run(until: Date().addingTimeInterval(23))
