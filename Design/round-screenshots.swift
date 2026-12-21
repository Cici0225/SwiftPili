#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

// Applies clean native screen corner rounding (transparent corners, zero fake bezel,
// zero overlays) at crisp 2x Retina resolution for fast GitHub README loading.

struct Shot {
	let src: String
	let dst: String
	let w: Int
	let h: Int
	let radius: CGFloat
}

let dir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "/tmp/real_shots"

let mapping: [Shot] = [
	Shot(src: "\(dir)/iphone-home.png", dst: "docs/images/screen-home.png", w: 804, h: 1748, radius: 96),
	Shot(src: "\(dir)/iphone-player-final.png", dst: "docs/images/screen-player.png", w: 804, h: 1748, radius: 96),
	Shot(src: "\(dir)/iphone-bangumi-final.png", dst: "docs/images/screen-bangumi.png", w: 804, h: 1748, radius: 96),
	Shot(src: "\(dir)/ipad-home-clean.png", dst: "docs/images/screen-ipad-home.png", w: 900, h: 1306, radius: 34),
	Shot(src: "\(dir)/ipad-player.png", dst: "docs/images/screen-ipad-player.png", w: 900, h: 1306, radius: 34),
	Shot(src: "\(dir)/ipad-bangumi-clean.png", dst: "docs/images/screen-ipad-bangumi.png", w: 900, h: 1306, radius: 34),
	Shot(src: "\(dir)/duo-home-final.png", dst: "docs/images/screen-duo-home.png", w: 1140, h: 802, radius: 42),
	Shot(src: "\(dir)/duo-player-clean.png", dst: "docs/images/screen-duo-player.png", w: 1140, h: 802, radius: 42),
	Shot(src: "\(dir)/duo-bangumi-clean.png", dst: "docs/images/screen-duo-bangumi.png", w: 1140, h: 802, radius: 42),
]

for item in mapping {
	let srcURL = URL(fileURLWithPath: item.src)
	let dstURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent(item.dst)
	guard let nsImg = NSImage(contentsOf: srcURL),
		  let cgImg = nsImg.cgImage(forProposedRect: nil, context: nil, hints: nil)
	else {
		fatalError("Missing source image: \(item.src)")
	}

	let rep = NSBitmapImageRep(
		bitmapDataPlanes: nil,
		pixelsWide: item.w,
		pixelsHigh: item.h,
		bitsPerSample: 8,
		samplesPerPixel: 4,
		hasAlpha: true,
		isPlanar: false,
		colorSpaceName: .deviceRGB,
		bytesPerRow: item.w * 4,
		bitsPerPixel: 32
	)!
	let nsCtx = NSGraphicsContext(bitmapImageRep: rep)!
	NSGraphicsContext.current = nsCtx
	let cg = nsCtx.cgContext

	let rect = CGRect(x: 0, y: 0, width: CGFloat(item.w), height: CGFloat(item.h))
	cg.clear(rect)
	let clipPath = CGPath(roundedRect: rect, cornerWidth: item.radius, cornerHeight: item.radius, transform: nil)
	cg.addPath(clipPath)
	cg.clip()
	cg.interpolationQuality = .high
	cg.draw(cgImg, in: rect)

	let png = rep.representation(using: .png, properties: [:])!
	try png.write(to: dstURL, options: .atomic)
	print("Wrote \(dstURL.path) (\(png.count / 1024) KB)")
}
