import Photos
import Vision
import UIKit
import ProductiumCore

final class ScreenshotWatcher: NSObject, PHPhotoLibraryChangeObserver {
    static let shared = ScreenshotWatcher()
    private static let seenKey = "photos.lastScreenshot"
    private var started = false

    var authorized: Bool {
        let s = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        return s == .authorized || s == .limited
    }

    func requestAccess() async -> Bool {
        let s = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        return s == .authorized || s == .limited
    }

    func start() {
        guard authorized, !started else { return }
        started = true
        PHPhotoLibrary.shared().register(self)
        Task { await check() }
    }

    func photoLibraryDidChange(_ changeInstance: PHChange) { Task { await check() } }

    /// Two screenshots in a row fire two changes; the second check waits for the first instead of racing it (each
    /// would read the same "last seen" and one screenshot could be missed or read twice).
    private actor Gate {
        var checking = false, again = false
        func enter() -> Bool {
            if checking { again = true; return false }
            checking = true
            return true
        }
        func next() -> Bool {
            if again { again = false; return true }
            checking = false
            return false
        }
    }
    private let gate = Gate()

    /// New screenshots since the last look: Vision reads them; Screen Time ones are applied on the phone, the image goes
    /// to the box only when the text can't be read; homework-looking ones are offered as tasks.
    func check() async {
        guard await gate.enter() else { return }
        repeat { await readNew() } while await gate.next()
    }

    private func readNew() async {
        let last = UserDefaults.standard.double(forKey: Self.seenKey)
        let opts = PHFetchOptions()
        opts.predicate = NSPredicate(format: "(mediaSubtypes & %d) != 0 AND creationDate > %@",
                                     PHAssetMediaSubtype.photoScreenshot.rawValue, Date(timeIntervalSince1970: max(last, Date().timeIntervalSince1970 - 86400)) as NSDate)
        opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        let assets = PHAsset.fetchAssets(with: .image, options: opts)
        var newest = last
        var list: [PHAsset] = []
        assets.enumerateObjects { a, _, _ in list.append(a) }
        for a in list {
            newest = max(newest, a.creationDate?.timeIntervalSince1970 ?? newest)
            guard let img = await image(a) else { continue }
            let text = await Self.ocr(img)
            await MainActor.run { AppModel.shared.screenshot(text: text, image: img) }
            UserDefaults.standard.set(newest, forKey: Self.seenKey)
        }
        UserDefaults.standard.set(newest, forKey: Self.seenKey)
    }

    private func image(_ a: PHAsset) async -> UIImage? {
        await withCheckedContinuation { c in
            let o = PHImageRequestOptions()
            o.deliveryMode = .highQualityFormat
            o.isSynchronous = false
            o.isNetworkAccessAllowed = false
            PHImageManager.default().requestImage(for: a, targetSize: CGSize(width: 1290, height: 2796), contentMode: .aspectFit, options: o) { img, info in
                if (info?[PHImageResultIsDegradedKey] as? Bool) == true { return }
                c.resume(returning: img)
            }
        }
    }

    /// On-device OCR (no network, no prompt): one line per text block, top to bottom.
    static func ocr(_ img: UIImage) async -> String {
        guard let cg = img.cgImage else { return "" }
        return await Task.detached(priority: .utility) {
            let req = VNRecognizeTextRequest()
            req.recognitionLevel = .accurate
            req.usesLanguageCorrection = false
            guard (try? VNImageRequestHandler(cgImage: cg).perform([req])) != nil else { return "" }
            let boxes = (req.results ?? []).compactMap { r -> OCRLines.Box? in
                guard let t = r.topCandidates(1).first?.string else { return nil }
                return OCRLines.Box(text: t, x: r.boundingBox.minX, y: r.boundingBox.minY, height: r.boundingBox.height)
            }
            return OCRLines.join(boxes)
        }.value
    }
}
