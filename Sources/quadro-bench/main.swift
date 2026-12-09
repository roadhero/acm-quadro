import Dispatch
import Foundation
import QuadroBench
import QuadroIOKit
import QuadroKit
import QuadroUSB

/// How long a command waits for the device to show up.
private let attachTimeout: Duration = .seconds(10)
/// How long `ladder persist` waits for the operator to cycle the power.
private let powerCycleTimeout: Duration = .seconds(120)

private func printError(_ text: String) {
  FileHandle.standardError.write(Data("\(text)\n".utf8))
}

/// A device as the command reaches it, with where the `IOReturn` of its
/// last transfer can be read.
private struct Route: Sendable {
  var transport: any QuadroTransport
  var lastIOReturn: @Sendable () async -> Int32?
}

/// The only place that chooses how reports reach `device`: at the start of
/// a command, and again for the device that comes back from a power cycle.
private func route(to device: IOKitDeviceInfo, _ choice: TransportChoice) throws(TransportError)
  -> Route
{
  switch choice {
  case .hid:
    return Route(transport: device.transport) { await device.transport.lastIOReturn }
  case .usb:
    let channel = try USBInterfaceChannel(locationID: device.locationID)
    return Route(
      transport: USBControlQuadroTransport(channel: channel, status: device.transport)
    ) { await channel.lastIOReturn }
  }
}

/// The route in use, which changes when the device comes back from a power
/// cycle.
private actor CurrentRoute {
  private var route: Route

  init(_ route: Route) {
    self.route = route
  }

  func replace(with route: Route) {
    self.route = route
  }

  func lastIOReturn() async -> Int32? {
    await route.lastIOReturn()
  }
}

/// Finds the device and runs `command` on it.
private func run(_ command: Command, _ options: Options) async -> Verdict {
  let provider = IOKitDeviceProvider()
  let device: IOKitDeviceInfo
  let first: Route
  do {
    device = try await provider.waitForDevice(serial: options.serial, timeout: attachTimeout)
  } catch {
    return .inconclusive("no QUADRO to work on: \(error)")
  }
  do {
    first = try route(to: device, options.transport)
  } catch {
    return .inconclusive("the vendor interface could not be opened: \(error); nothing was sent")
  }
  let current = CurrentRoute(first)

  let root = URL(fileURLWithPath: options.out, isDirectory: true)
  let sleep: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
  let context = BenchContext(
    serial: device.serial, transport: first.transport, device: device, root: root,
    backups: FileBackupStore(directory: root.appendingPathComponent("backups", isDirectory: true)),
    now: Date.init,
    sleep: sleep,
    confirm: { readLine()?.trimmingCharacters(in: .whitespaces).lowercased() == "y" },
    echo: { print($0) },
    awaitPowerCycle: {
      _ = try await Bench.awaitReattach(
        provider: provider, serial: device.serial, timeout: powerCycleTimeout, sleep: sleep)
      // The device that came back, with what IOKit knows of it now, by the
      // same route as before.
      let back = try await provider.waitForDevice(serial: device.serial, timeout: attachTimeout)
      let again = try route(to: back, options.transport)
      await current.replace(with: again)
      return again.transport
    },
    lastIOReturn: { await current.lastIOReturn() })
  // No line, as when standard input is closed, is no answer.
  var asking = context
  asking.answer = {
    readLine().map { $0.trimmingCharacters(in: .whitespaces).lowercased() == "y" }
  }
  return await Bench.execute(command, options: options, context: asking)
}

let invocation: Invocation
do {
  invocation = try Arguments.parse(Array(CommandLine.arguments.dropFirst()))
} catch {
  printError("quadro-bench: \(error.message)\n\n\(Arguments.usage)")
  exit(UsageError.exitCode)
}
guard case .run(let command, let options) = invocation else {
  print(Arguments.usage)
  exit(0)
}

// One program on a device at a time: the lock is asked for before any
// device is looked for, in the one directory the app asks in too, whatever
// `--out` is.
let work = Task {
  await Bench.underDeviceLock(
    for: command, in: DeviceLock.standardDirectory, now: Date(), timeZone: .current
  ) {
    await run(command, options)
  }
}

// Ctrl-C, `kill` and a closed terminal window cancel the command instead of
// killing the process, so `log` ends with its files closed and a result on
// record, and `ladder react` puts the device back.
let cancellers = Bench.cancellingSignals.map { number in
  signal(number, SIG_IGN)
  let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
  source.setEventHandler { @Sendable in work.cancel() }
  source.resume()
  return source
}

let verdict = await work.value
withExtendedLifetime(cancellers) {}
print(verdict)
exit(verdict.exitCode)
