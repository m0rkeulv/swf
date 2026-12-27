package swf.exporters;

import format.png.Data;
import format.png.Writer as PNGWriter;
import swf.data.consts.BitmapFormat;
import swf.data.consts.BlendMode;
import swf.data.consts.SoundCompression;
import swf.data.consts.SoundRate;
import swf.data.consts.SoundSize;
import swf.data.filters.IFilter;
import swf.data.SWFButtonRecord;
import swf.data.SWFSymbol;
import swf.exporters.animate.AnimateFilterType;
import swf.exporters.animate.AnimateFrameObjectType;
import swf.exporters.animate.AnimateShapeCommandType;
import swf.exporters.animate.AnimateSymbolType;
import swf.exporters.animate.binary.AnimateBinaryWriter;
import swf.exporters.animate.document.*;
import swf.exporters.animate.json.AnimateJsonWriter;
import swf.exporters.ShapeBitmapExporter;
import swf.exporters.ShapeBitmapExporter.BitmapFill;
import swf.exporters.ShapeCommandExporter;
import swf.tags.IDefinitionTag;
import swf.tags.TagDefineBits;
import swf.tags.TagDefineBitsJPEG2;
import swf.tags.TagDefineBitsJPEG3;
import swf.tags.TagDefineBitsLossless;
import swf.tags.TagDefineButton;
import swf.tags.TagDefineButton2;
import swf.tags.TagDefineEditText;
import swf.tags.TagDefineFont;
import swf.tags.TagDefineFont2;
import swf.tags.TagDefineFont4;
import swf.tags.TagDefineMorphShape;
import swf.tags.TagDefineScalingGrid;
import swf.tags.TagDefineShape;
import swf.tags.TagDefineSound;
import swf.tags.TagDefineSprite;
import swf.tags.TagDefineText;
import swf.tags.TagExportAssets;
import swf.tags.TagPlaceObject;
import swf.tags.TagSymbolClass;
import swf.timeline.Frame;
import swf.utils.SymbolUtils;
import swf.SWFRoot;
import swf.SWFTimelineContainer;
import haxe.Template;
import hxp.Haxelib;
import hxp.Log;
import hxp.Path;
import hxp.StringTools;
import lime.graphics.Image;
import lime.tools.Asset;
import swf.exporters.core.FilterType;
import swf.exporters.core.ShapeCommand;
import openfl.display.BitmapData;
import openfl.display.PNGEncoderOptions;
import openfl.errors.Error;
import openfl.geom.ColorTransform;
import openfl.geom.Matrix;
import openfl.geom.Rectangle;
import openfl.text.TextFormatAlign;
import openfl.utils.AssetManifest;
import openfl.utils.AssetType;
import openfl.utils.ByteArray;
import openfl.utils.Endian;
import swf.utils.Crc32;
import haxe.io.Bytes;
import haxe.io.BytesOutput;
import haxe.zip.Entry;
import haxe.zip.Writer as ZipWriter;
import haxe.Json;
import sys.io.File;
import sys.io.FileOutput;

using swf.exporters.FrameScriptParser.AVM2;

class AnimateLibraryExporter
{
	private var libraryData:AnimateDocument;
	private var manifestData:AssetManifest;
	private var outputList:List<Entry>;
	private var swfData:SWFRoot;
	private var symbols:Array<SWFSymbol>;
	private var symbolsByTagID:Map<Int, SWFSymbol>;
	private var targetPath:String;

	/** With `binary`, the bundle's document is `data.bin` (see `AnimateBinaryWriter`) instead of `data.json`. **/
	public function new(swfData:SWFRoot, targetPath:String, binary:Bool = false)
	{
		this.swfData = swfData;
		this.targetPath = targetPath;

		symbols = [];
		symbolsByTagID = new Map();

		for (tag in swfData.tags)
		{
			if (#if (haxe_ver >= 4.2) Std.isOfType #else Std.is #end (tag, TagSymbolClass))
			{
				for (symbol in cast(tag, TagSymbolClass).symbols)
				{
					symbols.push(symbol);
					symbolsByTagID.set(symbol.tagId, symbol);
				}
			}
			else if (#if (haxe_ver >= 4.2) Std.isOfType #else Std.is #end (tag, TagExportAssets))
			{
				for (symbol in cast(tag, TagExportAssets).symbols)
				{
					symbols.push(symbol);
					symbolsByTagID.set(symbol.tagId, symbol);
				}
			}
		}

		manifestData = new AssetManifest();
		libraryData = new AnimateDocument();
		outputList = new List();

		var uuid = StringTools.generateUUID(20);

		var dataName = binary ? "data.bin" : "data.json";
		manifestData.libraryType = "swf.exporters.animate.AnimateLibrary";
		manifestData.libraryArgs = [dataName, uuid];
		manifestData.version = 3;
		manifestData.assets = [];

		libraryData.uuid = uuid;
		libraryData.frameRate = swfData.frameRate;
		addSprite(swfData, true);

		for (symbol in symbols)
		{
			processSymbol(symbol);
		}

		// the same document either way: as JSON text, or as the bytes AnimateBinaryWriter makes of it
		var bytes:ByteArray;
		if (binary)
		{
			bytes = ByteArray.fromBytes(AnimateBinaryWriter.write(libraryData.frameRate, libraryData.uuid, libraryData.symbolList()));
		}
		else
		{
			var libraryJSON = AnimateJsonWriter.stringify(libraryData);
			bytes = new ByteArray();
			bytes.writeUTFBytes(libraryJSON);
		}
		var crc32 = Crc32.make(bytes);
		var fileSize = bytes.length;
		bytes.deflate();

		var entry:Entry = {
			fileName: dataName,
			fileSize: fileSize,
			fileTime: Date.now(),
			compressed: true,
			dataSize: bytes.length,
			data: bytes,
			crc32: crc32
		};
		outputList.add(entry);
		manifestData.assets.push({
			path: dataName,
			type: binary ? AssetType.BINARY : AssetType.TEXT
		});

		// var manifestJSON = manifestData.serialize();
		var manifestJSON = AnimateJsonWriter.value(manifestData);
		var bytes = new ByteArray();
		bytes.writeUTFBytes(manifestJSON);
		var crc32 = Crc32.make(bytes);
		var fileSize = bytes.length;
		bytes.deflate();

		var entry:Entry = {
			fileName: "library.json",
			fileSize: fileSize,
			fileTime: Date.now(),
			compressed: true,
			dataSize: bytes.length,
			data: bytes,
			crc32: crc32
		};
		outputList.add(entry);

		// TODO: Generated class names
		// generateSWFLiteClasses(srcPath, exportedClasses, swfLite, uuid, prefix);

		// 		var includeXML = '<?xml version="1.0" encoding="utf-8"?>
		// <library>

		// 	<source path="src" />

		// </library>';
		// 		var bytes = new ByteArray();
		// 		bytes.writeUTFString(includeXML, includeXML.length);
		// 		bytes.compress();

		// 		var entry:Entry = {
		// 			fileName: "include.xml",
		// 			fileSize: bytes.length,
		// 			fileTime: Date.now(),
		// 			compressed: true,
		// 			dataSize: 0,
		// 			data: bytes,
		// 			crc32: Crc32.make(bytes)
		// 		};
		// 		outputList.add(entry);

		var outputFile = File.write(targetPath, true);
		var writer = new ZipWriter(outputFile);
		writer.write(outputList);
		outputFile.close();
	}

	private function addButton(tag:IDefinitionTag):AnimateDocumentButton
	{
		var symbol = new AnimateDocumentButton();

		if (#if (haxe_ver >= 4.2) Std.isOfType #else Std.is #end (tag, IDefinitionTag))
		{
			symbol.id = untyped tag.characterId;
		}

		var processRecords = function(records:Array<SWFButtonRecord>)
		{
			if (records.length > 0)
			{
				var sprite = new AnimateDocumentSprite();

				var frame = new AnimateDocumentFrame();
				frame.objects = [];

				for (i in 0...records.length)
				{
					var object = records[i];

					var frameObject = new AnimateDocumentFrameObject();
					frameObject.type = AnimateFrameObjectType.CREATE;
					frameObject.symbol = object.characterId;
					frameObject.id = i;

					processTag(cast swfData.getCharacter(object.characterId));

					if (object.placeMatrix != null)
					{
						var matrix = object.placeMatrix.matrix.clone();
						matrix.tx *= (1 / 20);
						matrix.ty *= (1 / 20);

						frameObject.matrix = serializeMatrix(matrix);
					}

					if (object.colorTransform != null)
					{
						frameObject.colorTransform = serializeColorTransform(object.colorTransform.colorTransform);
					}

					if (object.hasBlendMode)
					{
						var blendMode = BlendMode.toString(object.blendMode);
						frameObject.blendMode = blendMode;
					}

					if (object.hasFilterList)
					{
						frameObject.filters = serializeFilters(object.filterList);
					}

					frameObject.depth = i;
					frameObject.clipDepth = 0;
					frameObject.visible = true;

					frame.objects.push(frameObject);
				}

				sprite.frames.push(frame);

				return sprite;
			}

			return null;
		}

		if (#if (haxe_ver >= 4.2) Std.isOfType #else Std.is #end (tag, TagDefineButton))
		{
			var defineButton:TagDefineButton = cast tag;

			symbol.downState = processRecords(defineButton.getRecordsByState(TagDefineButton.STATE_DOWN));
			symbol.hitState = processRecords(defineButton.getRecordsByState(TagDefineButton.STATE_HIT));
			symbol.overState = processRecords(defineButton.getRecordsByState(TagDefineButton.STATE_OVER));
			symbol.upState = processRecords(defineButton.getRecordsByState(TagDefineButton.STATE_UP));
		}
		else
		{
			var defineButton:TagDefineButton2 = cast tag;

			symbol.downState = processRecords(defineButton.getRecordsByState(TagDefineButton.STATE_DOWN));
			symbol.hitState = processRecords(defineButton.getRecordsByState(TagDefineButton.STATE_HIT));
			symbol.overState = processRecords(defineButton.getRecordsByState(TagDefineButton.STATE_OVER));
			symbol.upState = processRecords(defineButton.getRecordsByState(TagDefineButton.STATE_UP));
		}

		libraryData.symbols.set(symbol.id, symbol);

		return symbol;
	}

	private function addBitmap(tag:IDefinitionTag):AnimateDocumentBitmap
	{
		var alphaByteArray = null;
		var byteArray = null;
		var type = null;

		if (#if (haxe_ver >= 4.2) Std.isOfType #else Std.is #end (tag, TagDefineBitsLossless))
		{
			var data:TagDefineBitsLossless = cast tag;

			var transparent = (data.level > 1);
			var buffer = data.zlibBitmapData;
			buffer.uncompress();
			buffer.position = 0;

			if (data.bitmapFormat == BitmapFormat.BIT_8)
			{
				var palette = Bytes.alloc(data.bitmapColorTableSize * 3);
				var alpha = null;

				if (transparent) alpha = Bytes.alloc(data.bitmapColorTableSize);
				var index = 0;

				for (i in 0...data.bitmapColorTableSize)
				{
					palette.set(index++, buffer.readUnsignedByte());
					palette.set(index++, buffer.readUnsignedByte());
					palette.set(index++, buffer.readUnsignedByte());
					if (transparent) alpha.set(i, buffer.readUnsignedByte());
				}

				var paddedWidth:Int = Math.ceil(data.bitmapWidth / 4) * 4;
				var values = Bytes.alloc(data.bitmapWidth * data.bitmapHeight + data.bitmapHeight);
				index = 0;

				for (y in 0...data.bitmapHeight)
				{
					values.set(index++, 0);
					values.blit(index, buffer, buffer.position, data.bitmapWidth);
					index += data.bitmapWidth;
					buffer.position += paddedWidth;
				}

				var png = new List();
				png.add(CHeader({
					width: data.bitmapWidth,
					height: data.bitmapHeight,
					colbits: 8,
					color: ColIndexed,
					interlaced: false
				}));
				png.add(CPalette(palette));
				if (transparent) png.add(CUnknown("tRNS", alpha));
				var valuesBA:ByteArray = values;
				valuesBA.compress();
				png.add(CData(valuesBA));
				png.add(CEnd);

				var output = new BytesOutput();
				var writer = new PNGWriter(output);
				writer.write(png);

				byteArray = ByteArray.fromBytes(output.getBytes());
				type = BitmapType.PNG;
			}
			else
			{
				var bitmapData = new BitmapData(data.bitmapWidth, data.bitmapHeight, transparent);

				bitmapData.image.buffer.premultiplied = false;
				bitmapData.setPixels(bitmapData.rect, buffer);
				bitmapData.image.buffer.premultiplied = true;
				bitmapData.image.premultiplied = false;

				byteArray = bitmapData.encode(bitmapData.rect, new PNGEncoderOptions());
				type = BitmapType.PNG;
			}
		}
		else if (#if (haxe_ver >= 4.2) Std.isOfType #else Std.is #end (tag, TagDefineBitsJPEG2))
		{
			var data:TagDefineBitsJPEG2 = cast tag;

			if (#if (haxe_ver >= 4.2) Std.isOfType #else Std.is #end (tag, TagDefineBitsJPEG3))
			{
				var alpha = cast(tag, TagDefineBitsJPEG3).bitmapAlphaData;
				alpha.uncompress();
				alpha.position = 0;

				#if !nodejs
				var image = Image.fromBytes(data.bitmapData);
				#else
				var jpeg = js.Lib.require("jpeg-js");
				var bytes:Bytes = data.bitmapData;
				var image = jpeg.decode(bytes.getData());
				#end

				var values = Bytes.alloc(image.width * image.height + image.height);
				var index = 0;

				for (y in 0...image.height)
				{
					values.set(index++, 0);
					values.blit(index, alpha, alpha.position, image.width);
					index += image.width;
					alpha.position += image.width;
				}

				var png = new List();
				png.add(CHeader({
					width: image.width,
					height: image.height,
					colbits: 8,
					color: ColGrey(false),
					interlaced: false
				}));
				var valuesBA:ByteArray = values;
				valuesBA.compress();
				png.add(CData(valuesBA));
				png.add(CEnd);

				var output = new BytesOutput();
				var writer = new PNGWriter(output);
				writer.write(png);

				alphaByteArray = ByteArray.fromBytes(output.getBytes());
				byteArray = data.bitmapData;
				type = BitmapType.JPEG_ALPHA;
			}
			else
			{
				byteArray = data.bitmapData;
				type = BitmapType.JPEG;
			}
		}
		else if (#if (haxe_ver >= 4.2) Std.isOfType #else Std.is #end (tag, TagDefineBits))
		{
			var data:TagDefineBits = cast tag;

			byteArray = data.getImageData();
			type = BitmapType.JPEG;
		}

		if (byteArray != null)
		{
			var symbol = new AnimateDocumentBitmap();
			symbol.id = tag.characterId;
			symbol.path = "symbols/" + symbol.id + "." + (type == PNG ? "png" : "jpg");

			var entry:Entry = {
				fileName: symbol.path,
				fileSize: byteArray.length,
				fileTime: Date.now(),
				compressed: false,
				dataSize: 0,
				data: byteArray,
				crc32: Crc32.make(byteArray)
			};
			outputList.add(entry);

			manifestData.assets.push({
				path: symbol.path,
				type: AssetType.IMAGE
			});

			if (type == JPEG_ALPHA)
			{
				symbol.alpha = "symbols/" + symbol.id + "a.png";

				var entry:Entry = {
					fileName: symbol.alpha,
					fileSize: alphaByteArray.length,
					fileTime: Date.now(),
					compressed: false,
					dataSize: 0,
					data: alphaByteArray,
					crc32: Crc32.make(alphaByteArray)
				};
				outputList.add(entry);

				manifestData.assets.push({
					path: symbol.alpha,
					type: AssetType.IMAGE
				});
			}

			libraryData.symbols.set(symbol.id, symbol);

			return symbol;
		}

		return null;
	}

	private function addFont(tag:IDefinitionTag):AnimateDocumentFont
	{
		if (#if (haxe_ver >= 4.2) Std.isOfType #else Std.is #end (tag, TagDefineFont2))
		{
			var defineFont:TagDefineFont2 = cast tag;
			var symbol = new AnimateDocumentFont();
			symbol.id = defineFont.characterId;

			// for (i in 0...defineFont.glyphShapeTable.length) {
			//
			// var handler = new ShapeCommandExporter (data);
			// defineFont.export (handler, i);
			// symbol.glyphs.push (handler.commands);
			//
			// }

			// Exported outlines and metrics have the units of DefineFont3, 20480 to the em
			var scale = Std.int(20 / defineFont.unitDivisor);
			// symbol.advances = cast defineFont.fontAdvanceTable.copy ();
			symbol.ascent = defineFont.ascent * scale;
			symbol.bold = defineFont.bold;
			symbol.codes = defineFont.codeTable.copy();
			symbol.descent = defineFont.descent * scale;
			symbol.italic = defineFont.italic;
			symbol.leading = defineFont.leading * scale;
			symbol.name = defineFont.fontName;

			libraryData.symbols.set(symbol.id, symbol);

			return symbol;
		}
		else if (#if (haxe_ver >= 4.2) Std.isOfType #else Std.is #end (tag, TagDefineFont))
		{
			var defineFont:TagDefineFont = cast tag;
			// The oldest kind of font has only outlines, the rest is in a tag of its own
			var fontInfo = swfData.getFontInfo(defineFont.characterId);
			var symbol = new AnimateDocumentFont();
			symbol.id = defineFont.characterId;
			symbol.ascent = 0;
			symbol.bold = fontInfo != null && fontInfo.bold;
			symbol.codes = fontInfo != null ? fontInfo.codeTable.copy() : new Array<Int>();
			symbol.descent = 0;
			symbol.italic = fontInfo != null && fontInfo.italic;
			symbol.leading = 0;
			symbol.name = fontInfo != null ? fontInfo.fontName : null;

			libraryData.symbols.set(symbol.id, symbol);

			return symbol;
		}

		return null;
	}

	private function addGlyph(font:AnimateDocumentFont, defineFont:TagDefineFont, index:Int):Void
	{
		if (font.glyphs[index] != null) return;

		var handler = new ShapeCommandExporter(swfData);
		defineFont.export(handler, index);

		var commands:Array<Dynamic> = [];
		for (command in handler.commands)
		{
			switch (command)
			{
				case LineStyle(thickness, color, alpha, pixelHinting, scaleMode, startCaps, joints, miterLimit):
					if (thickness == null && color == null && alpha == null)
					{
						commands.push(AnimateShapeCommandType.CLEAR_LINE_STYLE);
					}
					else
					{
						commands.push(AnimateShapeCommandType.LINE_STYLE);
						commands.push(thickness);
						commands.push(color);
						commands.push(alpha);
						commands.push(pixelHinting);
						commands.push(scaleMode);
						commands.push(startCaps);
						commands.push(joints);
						commands.push(miterLimit);
					}

				case LineGradientStyle(type, colors, alphas, ratios, matrix, spreadMethod, interpolationMethod, focalPointRatio):
					commands.push(AnimateShapeCommandType.LINE_GRADIENT_STYLE);
					commands.push(type);
					commands.push(colors);
					commands.push(alphas);
					commands.push(ratios);
					commands.push(serializeMatrix(matrix));
					commands.push(spreadMethod);
					commands.push(interpolationMethod);
					commands.push(focalPointRatio);

				case BeginFill(color, alpha):
					commands.push(AnimateShapeCommandType.BEGIN_FILL);
					commands.push(color);
					commands.push(alpha);

				case BeginGradientFill(type, colors, alphas, ratios, matrix, spreadMethod, interpolationMethod, focalPointRatio):
					commands.push(AnimateShapeCommandType.BEGIN_GRADIENT_FILL);
					commands.push(type);
					commands.push(colors);
					commands.push(alphas);
					commands.push(ratios);
					commands.push(serializeMatrix(matrix));
					commands.push(spreadMethod);
					commands.push(interpolationMethod);
					commands.push(focalPointRatio);

				case BeginBitmapFill(bitmapID, matrix, repeat, smooth):
					commands.push(AnimateShapeCommandType.BEGIN_BITMAP_FILL);
					commands.push(bitmapID);
					commands.push(serializeMatrix(matrix));
					commands.push(repeat);
					commands.push(smooth);
					processTag(cast swfData.getCharacter(bitmapID));

				case EndFill:
					commands.push(AnimateShapeCommandType.END_FILL);

				case MoveTo(x, y):
					commands.push(AnimateShapeCommandType.MOVE_TO);
					commands.push(twip(x));
					commands.push(twip(y));

				case LineTo(x, y):
					commands.push(AnimateShapeCommandType.LINE_TO);
					commands.push(twip(x));
					commands.push(twip(y));

				case CurveTo(controlX, controlY, anchorX, anchorY):
					commands.push(AnimateShapeCommandType.CURVE_TO);
					commands.push(twip(controlX));
					commands.push(twip(controlY));
					commands.push(twip(anchorX));
					commands.push(twip(anchorY));

				default:
			}
		}

		font.glyphs[index] = commands;
		// Only the newer fonts have a layout, and not all of them
		if (#if (haxe_ver >= 4.2) Std.isOfType #else Std.is #end (defineFont, TagDefineFont2))
		{
			var advances = cast(defineFont, TagDefineFont2).fontAdvanceTable;
			if (index < advances.length)
			{
				font.advances[index] = advances[index] * Std.int(20 / defineFont.unitDivisor);
			}
		}
	}

	private function addGlyphs(defineFont:TagDefineFont2):Void
	{
		// Without a layout the font has no line height either, and dynamic text would take that from it
		if (defineFont.glyphShapeTable.length == 0 || !defineFont.hasLayout) return;

		// Dynamic text can show any character of its font, whatever it shows at first
		var font:AnimateDocumentFont = cast processTag(defineFont);
		for (index in 0...defineFont.glyphShapeTable.length)
		{
			addGlyph(font, defineFont, index);
		}
	}

	private function addShape(tag:TagDefineShape):AnimateDocumentSymbol
	{
		var handler = new ShapeCommandExporter(swfData);
		tag.export(handler);

		// TODO: Remove need for this optimization

		#if !disable_bitmap_optimization
		var bitmaps = ShapeBitmapExporter.process(handler);
		#else
		var bitmaps:Array<Dynamic> = null;
		#end

		if (bitmaps != null)
		{
			var symbol = new AnimateDocumentSprite();

			var frame = new AnimateDocumentFrame();
			frame.objects = [];
			var bitmap:BitmapFill;
			var frameObject:AnimateDocumentFrameObject;

			for (i in 0...bitmaps.length)
			{
				bitmap = bitmaps[i];

				processTag(cast swfData.getCharacter(bitmap.id));

				var bitmapSymbol = #if (haxe_ver >= 4.0) Std.downcast #else Std.instance #end (libraryData.symbols.get(bitmap.id), AnimateDocumentBitmap);

				if (bitmapSymbol != null)
				{
					// Use smoothing if a shape requests it

					if (bitmapSymbol.smooth == null && !bitmap.smooth)
					{
						bitmapSymbol.smooth = false;
					}
					else if (bitmapSymbol.smooth == false && bitmap.smooth)
					{
						bitmapSymbol.smooth = true;
					}
				}

				frameObject = new AnimateDocumentFrameObject();
				frameObject.symbol = bitmap.id;
				frameObject.type = AnimateFrameObjectType.CREATE;
				frameObject.id = i;
				frameObject.depth = i;
				frameObject.clipDepth = 0;
				frameObject.matrix = serializeMatrix(bitmap.transform);
				frameObject.visible = true;

				frame.objects.push(frameObject);
			}

			symbol.frames.push(frame);
			symbol.id = tag.characterId;

			libraryData.symbols.set(symbol.id, symbol);
			return symbol;
		}
		else
		{
			var symbol = new AnimateDocumentShape();
			symbol.id = tag.characterId;

			symbol.commands = serializeShapeCommands(handler.commands);
			libraryData.symbols.set(symbol.id, symbol);
			return symbol;
		}
	}

	private function addMorphShape(tag:TagDefineMorphShape):AnimateDocumentMorphShape
	{
		var symbol = new AnimateDocumentMorphShape();
		symbol.id = tag.characterId;

		// The start of the shape is always drawn, and timelines add the other ratios they use
		try
		{
			addMorphShapeRatio(symbol, 0);
		}
		catch (e:Error)
		{
			Log.warn("Skipping morph shape " + tag.characterId + ", its start and end edges do not match");
			return null;
		}

		libraryData.symbols.set(symbol.id, symbol);
		return symbol;
	}

	private function addMorphShapeRatio(symbol:AnimateDocumentMorphShape, ratio:Int):Void
	{
		if (symbol.ratios.indexOf(ratio) > -1) return;

		var tag:TagDefineMorphShape = cast swfData.getCharacter(symbol.id);
		var handler = new ShapeCommandExporter(swfData);
		tag.exportHandler = handler;
		tag.export(ratio / 65535);

		symbol.ratios.push(ratio);
		symbol.shapes.push(serializeShapeCommands(handler.commands));
	}

	private function serializeShapeCommands(shapeCommands:Array<ShapeCommand>):Array<Dynamic>
	{
		var commands:Array<Dynamic> = [];

		for (command in shapeCommands)
		{
			switch (command)
			{
				case LineStyle(thickness, color, alpha, pixelHinting, scaleMode, startCaps, joints, miterLimit):
					if (thickness == null && color == null && alpha == null)
					{
						commands.push(AnimateShapeCommandType.CLEAR_LINE_STYLE);
					}
					else
					{
						commands.push(AnimateShapeCommandType.LINE_STYLE);
						commands.push(thickness);
						commands.push(color);
						commands.push(alpha);
						commands.push(pixelHinting);
						commands.push(scaleMode);
						commands.push(startCaps);
						commands.push(joints);
						commands.push(miterLimit);
					}

				case LineGradientStyle(type, colors, alphas, ratios, matrix, spreadMethod, interpolationMethod, focalPointRatio):
					commands.push(AnimateShapeCommandType.LINE_GRADIENT_STYLE);
					commands.push(type);
					commands.push(colors);
					commands.push(alphas);
					commands.push(ratios);
					commands.push(serializeMatrix(matrix));
					commands.push(spreadMethod);
					commands.push(interpolationMethod);
					commands.push(focalPointRatio);

				case BeginFill(color, alpha):
					commands.push(AnimateShapeCommandType.BEGIN_FILL);
					commands.push(color);
					commands.push(alpha);

				case BeginGradientFill(type, colors, alphas, ratios, matrix, spreadMethod, interpolationMethod, focalPointRatio):
					commands.push(AnimateShapeCommandType.BEGIN_GRADIENT_FILL);
					commands.push(type);
					commands.push(colors);
					commands.push(alphas);
					commands.push(ratios);
					commands.push(serializeMatrix(matrix));
					commands.push(spreadMethod);
					commands.push(interpolationMethod);
					commands.push(focalPointRatio);

				case BeginBitmapFill(bitmapID, matrix, repeat, smooth):
					commands.push(AnimateShapeCommandType.BEGIN_BITMAP_FILL);
					commands.push(bitmapID);
					commands.push(serializeMatrix(matrix));
					commands.push(repeat);
					commands.push(smooth);
					processTag(cast swfData.getCharacter(bitmapID));

				case EndFill:
					commands.push(AnimateShapeCommandType.END_FILL);

				case MoveTo(x, y):
					commands.push(AnimateShapeCommandType.MOVE_TO);
					commands.push(twip(x));
					commands.push(twip(y));

				case LineTo(x, y):
					commands.push(AnimateShapeCommandType.LINE_TO);
					commands.push(twip(x));
					commands.push(twip(y));

				case CurveTo(controlX, controlY, anchorX, anchorY):
					commands.push(AnimateShapeCommandType.CURVE_TO);
					commands.push(twip(controlX));
					commands.push(twip(controlY));
					commands.push(twip(anchorX));
					commands.push(twip(anchorY));

				default:
			}
		}

		return commands;
	}

	private function addSprite(tag:SWFTimelineContainer, root:Bool = false):AnimateDocumentSprite
	{
		var symbol = new AnimateDocumentSprite();

		if (#if (haxe_ver >= 4.2) Std.isOfType #else Std.is #end (tag, IDefinitionTag))
		{
			symbol.id = untyped tag.characterId;
		}

		var instances = new Array<Int>();
		var lastModified = new Map<Int, Int>();
		var zeroCharacter = -1;

		var frame:AnimateDocumentFrame,
			frameObject:AnimateDocumentFrameObject,
			frameData:Frame,
			placeTag:TagPlaceObject;

		for (frameData in tag.frames)
		{
			frame = new AnimateDocumentFrame();

			if (frameData.labels != null)
			{
				frame.labels = frameData.labels;
			}

			instances.splice(0, instances.length);

			for (object in frameData.getObjectsSortedByDepth())
			{
				instances.push(object.placedAtIndex);

				if (object.placedAtIndex == 0 && object.characterId != zeroCharacter)
				{
					lastModified.remove(0);
					zeroCharacter = object.characterId;
				}

				if (!lastModified.exists(object.placedAtIndex))
				{
					processTag(cast swfData.getCharacter(object.characterId));

					placeTag = cast tag.tags[object.placedAtIndex];
				}
				else if (object.lastModifiedAtIndex > lastModified.get(object.placedAtIndex))
				{
					placeTag = cast tag.tags[object.lastModifiedAtIndex];
				}
				else
				{
					continue;
				}

				frameObject = new AnimateDocumentFrameObject();
				frameObject.symbol = object.characterId;
				frameObject.id = object.placedAtIndex;
				frameObject.name = placeTag.instanceName;

				if (!lastModified.exists(object.placedAtIndex))
				{
					frameObject.type = AnimateFrameObjectType.CREATE;
				}
				else
				{
					frameObject.type = AnimateFrameObjectType.UPDATE;
				}

				var characterSymbol = libraryData.symbols.get(object.characterId);
				if (characterSymbol != null && characterSymbol.type == AnimateSymbolType.MORPH_SHAPE)
				{
					if (placeTag.hasRatio)
					{
						frameObject.ratio = placeTag.ratio;
						addMorphShapeRatio(cast characterSymbol, placeTag.ratio);
					}
					else if (frameObject.type == AnimateFrameObjectType.CREATE)
					{
						frameObject.ratio = 0;
					}
				}

				if (placeTag.matrix != null)
				{
					var matrix = placeTag.matrix.matrix.clone();
					matrix.tx *= (1 / 20);
					matrix.ty *= (1 / 20);

					frameObject.matrix = serializeMatrix(matrix);
				}

				if (placeTag.colorTransform != null)
				{
					frameObject.colorTransform = serializeColorTransform(placeTag.colorTransform.colorTransform);
				}

				if (placeTag.hasFilterList)
				{
					frameObject.filters = serializeFilters(placeTag.surfaceFilterList);
				}

				frameObject.depth = placeTag.depth;
				frameObject.clipDepth = (placeTag.hasClipDepth ? placeTag.clipDepth : 0);

				if (placeTag.hasVisible)
				{
					frameObject.visible = placeTag.visible != 0;
				}

				if (placeTag.hasBlendMode)
				{
					var blendMode = BlendMode.toString(placeTag.blendMode);
					frameObject.blendMode = blendMode;
				}

				if (placeTag.hasCacheAsBitmap)
				{
					frameObject.cacheAsBitmap = placeTag.bitmapCache != 0;
				}

				if (placeTag.metaData != null)
				{
					frameObject.metaData = placeTag.metaData;
				}

				lastModified.set(object.placedAtIndex, object.lastModifiedAtIndex);

				if (frame.objects == null)
				{
					frame.objects = [];
				}

				frame.objects.push(frameObject);
			}

			// in ascending order: a map's key order differs between targets, and the output must not
			var destroyed = [for (id in lastModified.keys()) if (instances.indexOf(id) == -1) id];
			destroyed.sort(function(a, b) return a - b);
			for (id in destroyed)
			{
				lastModified.remove(id);

				frameObject = new AnimateDocumentFrameObject();
				frameObject.id = id;
				frameObject.type = AnimateFrameObjectType.DESTROY;

				if (frame.objects == null)
				{
					frame.objects = [];
				}

				frame.objects.push(frameObject);
			}

			symbol.frames.push(frame);
		}

		var scalingGrid = swfData.getScalingGrid(symbol.id);
		if (scalingGrid != null && scalingGrid.splitter != null)
		{
			symbol.scale9Grid = serializeRect(scalingGrid.splitter.rect);
		}

		var swfSymbol = symbolsByTagID.get(symbol.id);
		if (swfSymbol != null)
		{
			var scripts = FrameScriptParser.convertToJS(swfData, swfSymbol.name);
			if (scripts != null)
			{
				for (i in 0...scripts.length)
				{
					if (scripts[i] != null && symbol.frames[i] != null)
					{
						symbol.frames[i].scriptSource = scripts[i];
					}
				}
			}
		}

		if (root)
		{
			libraryData.root = symbol;
		}
		else
		{
			libraryData.symbols.set(symbol.id, symbol);
		}

		return symbol;
	}

	private function addDynamicText(tag:TagDefineEditText):AnimateDocumentDynamicText
	{
		var symbol = new AnimateDocumentDynamicText();

		symbol.id = tag.characterId;
		symbol.border = tag.border;

		if (tag.hasTextColor)
		{
			symbol.color = tag.textColor;
		}

		symbol.fontHeight = tag.fontHeight;
		symbol.multiline = tag.multiline;
		symbol.selectable = !tag.noSelect;

		if (tag.hasText)
		{
			symbol.html = tag.html;
			symbol.text = tag.initialText;
		}

		if (tag.hasLayout)
		{
			switch (tag.align)
			{
				case 0:
					symbol.align = "left";
				case 1:
					symbol.align = "right";
				case 2:
					symbol.align = "center";
				case 3:
					symbol.align = "justify";
			}

			symbol.leftMargin = tag.leftMargin;
			symbol.rightMargin = tag.rightMargin;
			symbol.indent = tag.indent;
			symbol.leading = tag.leading;
		}

		symbol.wordWrap = tag.wordWrap;
		symbol.input = !tag.readOnly;
		symbol.password = tag.password;

		// embedded fonts
		if (tag.hasFont)
		{
			var font:IDefinitionTag = cast swfData.getCharacter(tag.fontId);

			if (tag.useOutlines && #if (haxe_ver >= 4.2) Std.isOfType #else Std.is #end (font, TagDefineFont2))
			{
				addGlyphs(cast font);
			}

			symbol.fontID = tag.fontId;
			symbol.fontName = swfData.getFontName(tag.fontId);
		}

		// shared fonts
		if (tag.hasFontClass)
		{
			symbol.fontName = tag.fontClass;
		}

		symbol.rect = serializeRect(tag.bounds.rect);

		libraryData.symbols.set(symbol.id, symbol);

		return symbol;
	}

	private function addStaticText(tag:TagDefineText):AnimateDocumentStaticText
	{
		var symbol = new AnimateDocumentStaticText();
		symbol.id = tag.characterId;

		var records = [];

		var font:AnimateDocumentFont = null;
		var defineFont:TagDefineFont = null;

		for (record in tag.records)
		{
			var textRecord = new AnimateDocumentTextRecord();

			if (record.hasFont)
			{
				textRecord.fontID = record.fontId;

				defineFont = cast swfData.getCharacter(record.fontId);
				processTag(defineFont);
				font = #if (haxe_ver >= 4.0) Std.downcast #else Std.instance #end (libraryData.symbols.get(record.fontId), AnimateDocumentFont);
			}

			if (record.hasColor) textRecord.color = record.textColor;
			if (record.hasXOffset || record.hasYOffset)
			{
				textRecord.offset = [record.hasXOffset ? record.xOffset : 0, record.hasYOffset ? record.yOffset : 0];
			}
			textRecord.fontHeight = record.textHeight;

			var advances = [];
			var glyphs = [];

			if (font != null)
			{
				for (glyphEntry in record.glyphEntries)
				{
					var index = glyphEntry.index;

					advances.push(glyphEntry.advance);
					glyphs.push(index);

					addGlyph(font, defineFont, index);
				}
			}

			textRecord.advances = advances;
			textRecord.glyphs = glyphs;
			records.push(textRecord);
		}

		symbol.records = records;

		var matrix = tag.textMatrix.matrix.clone();
		matrix.tx *= (1 / 20);
		matrix.ty *= (1 / 20);

		symbol.matrix = serializeMatrix(matrix);

		libraryData.symbols.set(symbol.id, symbol);

		return symbol;
	}

	private function addSound(tag:IDefinitionTag):AnimateDocumentSound
	{
		if (#if (haxe_ver >= 4.2) Std.isOfType #else Std.is #end (tag, TagDefineSound))
		{
			var defineSound:TagDefineSound = cast tag;

			var type:SoundType = switch (defineSound.soundFormat)
			{
				case 0: SoundType.UNCOMPRESSED_NATIVE_ENDIAN;
				case 1: SoundType.ADPCM;
				case 2: SoundType.MP3;
				case 3: SoundType.UNCOMPRESSED_LITTLE_ENDIAN;
				case 4: SoundType.NELLYMOSER_16_KHZ;
				case 5: SoundType.NELLYMOSER_8_KHZ;
				case 6: SoundType.NELLYMOSER;
				case 11: SoundType.SPEEX;
				case _: throw("invalid sound type!");
			}

			var byteArray:ByteArray = null;
			var extension:String = null;

			switch (type)
			{
				case MP3:
					// skip SeekSamples, the rest is MP3 frames
					byteArray = new ByteArray();
					if (defineSound.soundData.length > 2)
					{
						byteArray.writeBytes(defineSound.soundData, 2, defineSound.soundData.length - 2);
					}
					extension = "mp3";

				case UNCOMPRESSED_NATIVE_ENDIAN, UNCOMPRESSED_LITTLE_ENDIAN:
					byteArray = createWAV(defineSound);
					extension = "wav";

				default:
					Log.warn("Skipping sound " + tag.characterId + ", " + SoundCompression.toString(defineSound.soundFormat)
						+ " sounds cannot be exported");
					return null;
			}

			var symbol = new AnimateDocumentSound();
			symbol.id = tag.characterId;
			symbol.path = "sounds/" + symbol.id + "." + extension;

			var entry:Entry = {
				fileName: symbol.path,
				fileSize: byteArray.length,
				fileTime: Date.now(),
				compressed: false,
				dataSize: 0,
				data: byteArray,
				crc32: Crc32.make(byteArray)
			};
			outputList.add(entry);

			manifestData.assets.push({
				path: symbol.path,
				type: AssetType.SOUND
			});

			libraryData.symbols.set(symbol.id, symbol);

			return symbol;
		}

		return null;
	}

	private function createWAV(defineSound:TagDefineSound):ByteArray
	{
		var pcm = defineSound.soundData;
		var channels = defineSound.soundType == swf.data.consts.SoundType.STEREO ? 2 : 1;
		var bitsPerSample = defineSound.soundSize == SoundSize.BIT_16 ? 16 : 8;
		var sampleRate = switch (defineSound.soundRate)
		{
			case SoundRate.KHZ_5: 5512;
			case SoundRate.KHZ_11: 11025;
			case SoundRate.KHZ_22: 22050;
			default: 44100;
		}
		var blockAlign = channels * Std.int(bitsPerSample / 8);
		var padding = pcm.length % 2;

		var wav = new ByteArray();
		wav.endian = Endian.LITTLE_ENDIAN;
		wav.writeUTFBytes("RIFF");
		wav.writeInt(36 + pcm.length + padding);
		wav.writeUTFBytes("WAVE");
		wav.writeUTFBytes("fmt ");
		wav.writeInt(16);
		wav.writeShort(1); // PCM
		wav.writeShort(channels);
		wav.writeInt(sampleRate);
		wav.writeInt(sampleRate * blockAlign);
		wav.writeShort(blockAlign);
		wav.writeShort(bitsPerSample);
		wav.writeUTFBytes("data");
		wav.writeInt(pcm.length);
		wav.writeBytes(pcm, 0, pcm.length);
		if (padding > 0) wav.writeByte(0);
		return wav;
	}

	/**
		Generates linkage classes as template assets, and returns their class names.

		If `includedClasses` is provided, it is filled with the generated classes that are
		safe to compile without being referenced: classes that only depend on OpenFL and
		other included classes, and not on ActionScript classes outside of this library.
	**/
	public function generateClasses(targetPath:String, output:Array<Asset>, prefix:String = "", includedClasses:Array<String> = null):Array<String>
	{
		#if commonjs
		var bitmapDataTemplate = File.getContent(Path.combine(js.Node.__dirname, "../templates/animate/BitmapData.mtt"));
		var movieClipTemplate = File.getContent(Path.combine(js.Node.__dirname, "../templates/animate/MovieClip.mtt"));
		var simpleButtonTemplate = File.getContent(Path.combine(js.Node.__dirname, "../templates/animate/SimpleButton.mtt"));
		#else
		var bitmapDataTemplate = File.getContent(Haxelib.getPath(new Haxelib("swf"), true) + "/templates/animate/BitmapData.mtt");
		var movieClipTemplate = File.getContent(Haxelib.getPath(new Haxelib("swf"), true) + "/templates/animate/MovieClip.mtt");
		var simpleButtonTemplate = File.getContent(Haxelib.getPath(new Haxelib("swf"), true) + "/templates/animate/SimpleButton.mtt");
		#end

		var generatedClasses = [];
		var classDependencies = new Map<String, Array<String>>();

		var libraryClassNames = new Map<String, Bool>();
		for (symbol in libraryData.symbols)
		{
			if (symbol.className != null)
			{
				libraryClassNames.set(symbol.className, true);
			}
		}

		for (symbolID in libraryData.symbols.keys())
		{
			var symbol = libraryData.symbols.get(symbolID);
			var templateData = null;
			var baseClassName = null;

			var type = symbol.type;

			if (type == BITMAP)
			{
				templateData = bitmapDataTemplate;
			}
			else if (type == SPRITE)
			{
				templateData = movieClipTemplate;
				baseClassName = symbol.baseClassName;
				// a base class from this library is generated too, with the same prefix
				if (baseClassName != null && libraryClassNames.exists(baseClassName))
				{
					baseClassName = SymbolUtils.formatClassName(baseClassName, prefix);
				}
			}
			else if (type == BUTTON)
			{
				templateData = simpleButtonTemplate;
			}
			else
			{
				continue;
			}

			if (templateData != null && symbol.className != null)
			{
				var className:String = symbol.className;
				className = SymbolUtils.formatClassName(className, prefix);
				var hidden = false;

				var name = className;
				var packageName = "";

				var lastIndexOfPeriod = className.lastIndexOf(".");

				if (lastIndexOfPeriod > -1)
				{
					packageName = className.substr(0, lastIndexOfPeriod);
					if (packageName.length > 0)
					{
						packageName = packageName.charAt(0).toLowerCase() + packageName.substr(1);
					}

					name = className.substr(lastIndexOfPeriod + 1);
				}

				// TODO: Is this right? Is this hard-coded in Flash Player for internal classes?
				if (packageName == "privatePkg") continue;

				var classProperties = [];
				var objectReferences = new Map<String, Bool>();

				if (type == SPRITE)
				{
					var frames = cast(symbol, AnimateDocumentSprite).frames;

					if (frames.length > 0 && frames[0].objects != null)
					{
						for (frame in frames)
						{
							var objects = frame.objects;
							if (objects != null)
							{
								for (object in objects)
								{
									if (object.name != null && !objectReferences.exists(object.name))
									{
										if (libraryData.symbols.exists(object.symbol))
										{
											var childSymbol = libraryData.symbols.get(object.symbol);
											var childClassName = childSymbol.className;

											if (childClassName == null)
											{
												var childType = childSymbol.type;
												if (childType == SPRITE)
												{
													childClassName = "openfl.display.MovieClip";
												}
												else if (childType == BITMAP)
												{
													childClassName = "openfl.display.BitmapData";
												}
												else if (childType == SHAPE)
												{
													childClassName = "openfl.display.Shape";
												}
													// else if (childType == BITMAP)
													// {
													// 	childClassName = "openfl.display.Bitmap";
												// }
												else if (childType == DYNAMIC_TEXT)
												{
													childClassName = "openfl.text.TextField";
												}
												else if (childType == BUTTON)
												{
													childClassName = "openfl.display.SimpleButton";
												}
												else
												{
													childClassName = "Dynamic";
												}
											}
											else
											{
												if (StringTools.startsWith(childClassName, "privatePkg."))
												{
													childClassName = "Dynamic";
													hidden = true;
												}
												else
												{
													childClassName = SymbolUtils.formatClassName(childClassName, prefix);
												}
											}

											if (childClassName != null)
											{
												objectReferences[object.name] = true;
												classProperties.push({name: object.name, type: childClassName, hidden: true});
											}
										}
									}
								}
							}
						}
					}
				}

				var context:Dynamic = {
					UUID: libraryData.uuid,
					PACKAGE_NAME: packageName,
					NATIVE_CLASS_NAME: className,
					CLASS_NAME: name,
					SYMBOL_ID: symbolID,
					PREFIX: "",
					CLASS_PROPERTIES: classProperties
				};

				if (baseClassName != null)
				{
					context.BASE_CLASS_NAME = baseClassName;
				}

				var template = new Template(templateData);

				var templateFile = new Asset("", Path.combine(Path.combine(targetPath, Path.directory(className.split(".").join("/"))), name + ".hx"),
					// the tools' own enum: a cast from openfl's String abstract fails on HashLink
					lime.tools.AssetType.TEMPLATE);
				templateFile.embed = false;
				templateFile.data = template.execute(context);
				output.push(templateFile);

				var generatedClassName = (packageName.length > 0 ? packageName + "." : "") + name;
				generatedClasses.push(generatedClassName);

				var dependencies = [];
				if (baseClassName != null)
				{
					dependencies.push(baseClassName);
				}
				for (property in classProperties)
				{
					var propertyType:String = property.type;
					if (propertyType != "Dynamic" && !StringTools.startsWith(propertyType, "openfl."))
					{
						dependencies.push(propertyType);
					}
				}
				classDependencies.set(generatedClassName, dependencies);
			}
		}

		if (includedClasses != null)
		{
			var included = new Map<String, Bool>();
			for (className in generatedClasses)
			{
				included.set(className, true);
			}

			var changed = true;
			while (changed)
			{
				changed = false;
				for (className in generatedClasses)
				{
					if (!included.exists(className)) continue;

					for (dependency in classDependencies.get(className))
					{
						if (!included.exists(dependency))
						{
							included.remove(className);
							changed = true;
							break;
						}
					}
				}
			}

			for (className in generatedClasses)
			{
				if (included.exists(className))
				{
					includedClasses.push(className);
				}
			}
		}

		return generatedClasses;
	}

	private function processSymbol(symbol:swf.data.SWFSymbol):Void
	{
		var data2 = processTag(cast swfData.getCharacter(symbol.tagId));

		if (data2 == null && (symbol.tagId == 0 || ~/_fla\.MainTimeline$/.match(symbol.name)))
		{
			data2 = libraryData.root;
		}

		if (data2 != null && symbol.name != null)
		{
			data2.className = symbol.name;
			data2.baseClassName = FrameScriptParser.getBaseClassName(swfData, symbol.name);
		}
	}

	private function processTag(tag:IDefinitionTag):AnimateDocumentSymbol
	{
		if (tag == null) return null;

		if (!libraryData.symbols.exists(tag.characterId))
		{
			if (#if (haxe_ver >= 4.2) Std.isOfType #else Std.is #end (tag, TagDefineSprite))
			{
				return addSprite(cast tag);
			}
			else if (#if (haxe_ver >= 4.2) Std.isOfType #else Std.is #end (tag, TagDefineBits)
				|| #if (haxe_ver >= 4.2) Std.isOfType #else Std.is #end (tag, TagDefineBitsJPEG2)
				|| #if (haxe_ver >= 4.2) Std.isOfType #else Std.is #end (tag, TagDefineBitsLossless))
			{
				return addBitmap(tag);
			}
			else if (#if (haxe_ver >= 4.2) Std.isOfType #else Std.is #end (tag, TagDefineButton)
				|| #if (haxe_ver >= 4.2) Std.isOfType #else Std.is #end (tag, TagDefineButton2))
			{
				return addButton(cast tag);
			}
			else if (#if (haxe_ver >= 4.2) Std.isOfType #else Std.is #end (tag, TagDefineEditText))
			{
				return addDynamicText(cast tag);
			}
			else if (#if (haxe_ver >= 4.2) Std.isOfType #else Std.is #end (tag, TagDefineText))
			{
				return addStaticText(cast tag);
			}
			else if (#if (haxe_ver >= 4.2) Std.isOfType #else Std.is #end (tag, TagDefineShape))
			{
				return addShape(cast tag);
			}
			else if (#if (haxe_ver >= 4.2) Std.isOfType #else Std.is #end (tag, TagDefineMorphShape))
			{
				return addMorphShape(cast tag);
			}
			else if (#if (haxe_ver >= 4.2) Std.isOfType #else Std.is #end (tag, TagDefineFont)
				|| #if (haxe_ver >= 4.2) Std.isOfType #else Std.is #end (tag, TagDefineFont4))
			{
				return addFont(tag);
			}
			else if (#if (haxe_ver >= 4.2) Std.isOfType #else Std.is #end (tag, TagDefineSound))
			{
				return addSound(tag);
			}

			return null;
		}
		else
		{
			return libraryData.symbols.get(tag.characterId);
		}
	}

	private function serializeColorTransform(colorTransform:ColorTransform):Array<Int>
	{
		return [
			twip(colorTransform.redMultiplier),
			twip(colorTransform.greenMultiplier),
			twip(colorTransform.blueMultiplier),
			twip(colorTransform.alphaMultiplier),
			twip(colorTransform.redOffset),
			twip(colorTransform.greenOffset),
			twip(colorTransform.blueOffset),
			twip(colorTransform.alphaOffset)
		];
	}

	private function serializeFilters(filters:Array<IFilter>):Array<Array<Dynamic>>
	{
		if (filters == null || filters.length == 0) return null;

		var result:Array<Array<Dynamic>> = [];

		for (filter in filters)
		{
			var type = filter.type;

			if (type != null)
			{
				switch (type)
				{
					case BlurFilter(blurX, blurY, quality):
						result.push([AnimateFilterType.BLUR, blurX, blurY, quality]);

					case ColorMatrixFilter(matrix):
						result.push([AnimateFilterType.COLOR_MATRIX, matrix]);

					case DropShadowFilter(distance, angle, color, alpha, blurX, blurY, strength, quality, inner, knockout, hideObject):
						result.push([
							AnimateFilterType.DROP_SHADOW,
							distance,
							angle,
							color,
							alpha,
							blurX,
							blurY,
							strength,
							quality,
							inner,
							knockout,
							hideObject
						]);

					case GlowFilter(color, alpha, blurX, blurY, strength, quality, inner, knockout):
						result.push([
							AnimateFilterType.GLOW,
							color,
							alpha,
							blurX,
							blurY,
							strength,
							quality,
							inner,
							knockout
						]);

					case GradientGlowFilter(distance, angle, colors, alphas, ratios, blurX, blurY, strength, quality, type, knockout):
						result.push([
							AnimateFilterType.GRADIENT_GLOW,
							distance,
							angle,
							colors,
							alphas,
							ratios,
							blurX,
							blurY,
							strength,
							quality,
							type,
							knockout
						]);

					case GradientBevelFilter(distance, angle, colors, alphas, ratios, blurX, blurY, strength, quality, type, knockout):
						result.push([
							AnimateFilterType.GRADIENT_BEVEL,
							distance,
							angle,
							colors,
							alphas,
							ratios,
							blurX,
							blurY,
							strength,
							quality,
							type,
							knockout
						]);
				}
				// filterClasses.set (Type.getClassName (Type.getClass (surfaceFilter.filter)), true);
			}
		}

		return result;
	}

	private function serializeMatrix(matrix:Matrix):Array<Float>
	{
		return [matrix.a, matrix.b, matrix.c, matrix.d, twip(matrix.tx), twip(matrix.ty)];
	}

	private function serializeRect(rect:Rectangle):Array<Int>
	{
		return [twip(rect.x), twip(rect.y), twip(rect.width), twip(rect.height)];
	}

	private inline function twip(value:Float):Int
	{
		return Math.round(value * 20);
	}
}

private enum BitmapType
{
	PNG;
	JPEG_ALPHA;
	JPEG;
}

private enum SoundType
{
	UNCOMPRESSED_NATIVE_ENDIAN;
	ADPCM;
	MP3;
	UNCOMPRESSED_LITTLE_ENDIAN;
	NELLYMOSER_16_KHZ;
	NELLYMOSER_8_KHZ;
	NELLYMOSER;
	SPEEX;
}
