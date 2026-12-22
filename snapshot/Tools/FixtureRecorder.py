import sys
from pathlib import Path
s = Path('Sources/InlineRecorder.swift').read_text()
assert 'stream.stopCapture { @Sendable' in s
s = s.replace('Profile.active.recordingFPS', '30')
def replace(start, end, replacement):
    global s
    a = s.index(start)
    b = s.index(end, a + len(start))
    s = s[:a] + replacement + s[b:]
replace('    func start(screen:', '        guard destination.isFileURL',
        '    func startSynthetic(window: SCWindow, destination: URL) async throws {\n'
        '        precondition(window.owningApplication?.processID == getpid())\n'
        '        guard phase == .idle else { throw Problem("busy") }\n')
replace('        let displayID =', '        let id = UUID()', '')
replace('                        let content = try await SCShareableContent.', '                        config.minimumFrameInterval', '''
                        guard let self, self.recordingID == id, self.phase == .starting else { return }
                        let filter = SCContentFilter(desktopIndependentWindow: window)
                        let config = SCStreamConfiguration()
                        config.ignoreShadowsSingleWindow = true
                        config.width = 320
                        config.height = 180
''')
assert 'SCContentFilter(display:' not in s and 'desktopIndependentWindow: window' in s
s = s.replace('config.width = 320', 'config.width = ' + str(int(sys.argv[2])))
s = s.replace('config.height = 180', 'config.height = ' + str(int(sys.argv[3])))
Path(sys.argv[1], 'FixtureRecorder.swift').write_text(s)
