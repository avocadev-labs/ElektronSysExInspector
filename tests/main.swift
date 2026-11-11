import Foundation

protocolTests()
objectTests()
assessmentTests()
comparisonTests()

if failures.isEmpty {
    print("\(checks) checks PASS")
} else {
    failures.forEach { print("FAIL \($0)") }
    print("\(failures.count) of \(checks) checks FAILED")
    exit(1)
}
