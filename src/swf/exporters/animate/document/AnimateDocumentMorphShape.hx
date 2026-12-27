package swf.exporters.animate.document;

import swf.exporters.animate.AnimateSymbolType;

class AnimateDocumentMorphShape extends AnimateDocumentSymbol
{
	/** The ratios the timelines use, from 0 (always there) to 65535. **/
	public var ratios:Array<Int>;

	/** The shape at each of the ratios, as `AnimateDocumentShape.commands` holds it. **/
	public var shapes:Array<Array<Dynamic>>;

	public function new()
	{
		super(MORPH_SHAPE);
		ratios = [];
		shapes = [];
	}
}
