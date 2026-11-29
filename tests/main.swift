import Foundation

protocolTests()
objectTests()
assessmentTests()
comparisonTests()
requestTests()
sampleTests()
umpTests()
planTests()
writerTests()
windowPlacementTests()
await engineTests()
await fixtureTests()
await midiLoopbackTests()

if failures.isEmpty {
    print("\(checks) checks PASS")
} else {
    failures.forEach { print("FAIL \($0)") }
    print("\(failures.count) of \(checks) checks FAILED")
    exit(1)
}
