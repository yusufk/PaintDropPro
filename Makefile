.PHONY: run debug universal dmg test bench

run:
	./run.sh Release

debug:
	./run.sh Debug

universal:
	xcodegen generate
	xcodebuild -project PaintDropPro.xcodeproj -scheme PaintDropPro -configuration Release ARCHS="x86_64 arm64" ONLY_ACTIVE_ARCH=NO CODE_SIGN_IDENTITY="-" -derivedDataPath build build
	lipo -archs build/Build/Products/Release/PaintDropPro.app/Contents/MacOS/PaintDropPro

dmg: universal
	./scripts/package-dmg.sh 0.1.1

test:
	swift test

bench:
	swift run -c release bench
