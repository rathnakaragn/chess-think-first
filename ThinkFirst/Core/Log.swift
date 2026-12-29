import os

/// One logger per subsystem. `log stream --predicate 'subsystem == "com.cybersecify.manualanalysis"'`.
enum Log {
    private static let subsystem = "com.cybersecify.manualanalysis"
    static let store = Logger(subsystem: subsystem, category: "store")
    static let net = Logger(subsystem: subsystem, category: "net")
    static let importer = Logger(subsystem: subsystem, category: "import")
}
