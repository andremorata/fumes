import Darwin
import Foundation

extension Process {
    // waitUntilExit pode ficar preso no run loop de outra thread após um await.
    private func exited(by deadline: ContinuousClock.Instant) -> Bool {
        while isRunning {
            guard ContinuousClock.now < deadline else { return false }
            usleep(5_000)
        }
        return true
    }

    package func stopCLI() {
        guard isRunning else { return }
        let pid = processIdentifier
        let target = getpgid(pid) == pid ? -pid : pid
        kill(target, SIGTERM)
        if !exited(by: .now + .milliseconds(100)) {
            kill(target, SIGKILL)
            _ = exited(by: .now + .milliseconds(100))
        }
    }
}
