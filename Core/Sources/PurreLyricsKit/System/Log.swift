import os

public enum Log {
    private static let subsystem = "com.aououou.PurreLyrics"

    public static let app = Logger(subsystem: subsystem, category: "app")
    public static let bridge = Logger(subsystem: subsystem, category: "bridge")
    public static let lyrics = Logger(subsystem: subsystem, category: "lyrics")
    public static let engine = Logger(subsystem: subsystem, category: "engine")
}
