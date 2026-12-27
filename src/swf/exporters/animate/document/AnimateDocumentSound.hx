package swf.exporters.animate.document;

import swf.exporters.animate.AnimateSymbolType;

class AnimateDocumentSound extends AnimateDocumentSymbol
{
	/** The sound file in the bundle. **/
	public var path:String;

	public function new()
	{
		super(SOUND);
	}
}
