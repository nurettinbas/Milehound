import CoreVideo
import UIKit
import XCTest
@testable import Milehound

final class VehiclePhotoBackgroundRemoverTests: XCTestCase {
    func testLargestInstanceWinsOverSmallerSubjects() throws {
        // 1 = a person beside the vehicle, 2 = the vehicle.
        let mask = try makeMask(width: 40, height: 20) { x, _ in
            if x < 4 { return 1 }
            return x >= 10 && x < 34 ? 2 : 0
        }
        XCTAssertEqual(VehiclePhotoBackgroundRemover.largestInstance(in: mask), 2)
    }

    func testEmptyMaskHasNoSubject() throws {
        let mask = try makeMask(width: 40, height: 20) { _, _ in 0 }
        XCTAssertNil(VehiclePhotoBackgroundRemover.largestInstance(in: mask))
    }

    func testSpeckIsNotASubject() throws {
        let mask = try makeMask(width: 100, height: 100) { x, y in x < 5 && y < 5 ? 1 : 0 }
        XCTAssertNil(VehiclePhotoBackgroundRemover.largestInstance(in: mask))
    }

    /// A wide cutout must fit the square crop window at the default zoom, bumpers included.
    func testCutoutIsCenteredOnClearSquare() throws {
        let square = VehiclePhotoBackgroundRemover.centeredOnSquare(makeSolid(width: 400, height: 150))
        XCTAssertEqual(square.size.width, square.size.height)
        XCTAssertGreaterThan(square.size.width, 400)
        XCTAssertTrue(VehiclePhotoStore.imageHasAlpha(square))
        let expected = (400.0 * 150.0) / Double(square.size.width * square.size.height)
        XCTAssertEqual(VehiclePhotoStore.opaquePixelCoverage(square), expected, accuracy: 0.01)
    }

    func testCutoutKeepsClearBackgroundThroughCropAndSave() async throws {
        let square = VehiclePhotoBackgroundRemover.centeredOnSquare(makeSolid(width: 400, height: 150))
        let cropped = try XCTUnwrap(VehiclePhotoCropMath.renderSquare(
            image: square,
            cropSide: 132,
            userScale: VehiclePhotoCropMath.defaultUserScale,
            offset: .zero
        ))
        let thumb = try await VehiclePhotoStore.makeThumbnail(from: cropped)
        XCTAssertEqual(thumb.format, .png)
    }

    func testBackgroundIsReportedOnlyForFullPhotos() async {
        let photo = makeSolid(width: 200, height: 120)
        let photoHasBackground = await VehiclePhotoBackgroundRemover.hasBackground(photo)
        XCTAssertTrue(photoHasBackground)

        let cutout = VehiclePhotoBackgroundRemover.centeredOnSquare(photo)
        let cutoutHasBackground = await VehiclePhotoBackgroundRemover.hasBackground(cutout)
        XCTAssertFalse(cutoutHasBackground)
    }

    private func makeSolid(width: CGFloat, height: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let size = CGSize(width: width, height: height)
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor.orange.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }

    private func makeMask(
        width: Int,
        height: Int,
        label: (Int, Int) -> UInt8
    ) throws -> CVPixelBuffer {
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_OneComponent8, nil, &buffer)
        let mask = try XCTUnwrap(buffer)
        CVPixelBufferLockBaseAddress(mask, [])
        defer { CVPixelBufferUnlockBaseAddress(mask, []) }
        let bytes = try XCTUnwrap(CVPixelBufferGetBaseAddress(mask)).assumingMemoryBound(to: UInt8.self)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(mask)
        for y in 0 ..< height {
            for x in 0 ..< width {
                bytes[y * bytesPerRow + x] = label(x, y)
            }
        }
        return mask
    }
}
