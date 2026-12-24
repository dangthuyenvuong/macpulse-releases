import Foundation

/// Files shown as a preview instead of as text.
public enum FilePreview {
    private static let extensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "avif", "bmp", "tif", "tiff", "icns", "ico", "psd",
        "pdf",
        "mp4", "mov", "m4v", "mp3", "wav", "m4a", "aac", "aif", "aiff", "flac",
        "doc", "docx", "xls", "xlsx", "ppt", "pptx", "pages", "numbers", "key", "rtf",
        "ttf", "otf", "ttc", "usdz",
    ]

    public static func isPreviewable(fileName: String) -> Bool {
        extensions.contains((fileName as NSString).pathExtension.lowercased())
    }
}
