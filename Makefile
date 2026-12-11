.PHONY: run debug universal test bench

run:
	./run.sh Release

debug:
	./run.sh Debug

universal:
	xcodegen generate
	xcodebuild -project PaintDropPro.xcodeproj -scheme PaintDropPro -configuration Release ARCHS="x86_64 arm64" ONLY_ACTIVE_ARCH=NO -derivedDataPath build build
	lipo -archs build/Build/Products/Release/PaintDropPro.app/Contents/MacOS/PaintDropPro

test:
	swift test

bench:
	swift run -c release bench
