#import "Basic";

PERMUTATION :: s32.[
	151,160,137,91,90,15,
	131,13,201,95,96,53,194,233,7,225,140,36,103,30,69,142,8,99,37,240,21,10,23,
	190, 6,148,247,120,234,75,0,26,197,62,94,252,219,203,117,35,11,32,57,177,33,
	88,237,149,56,87,174,20,125,136,171,168, 68,175,74,165,71,134,139,48,27,166,
	77,146,158,231,83,111,229,122,60,211,133,230,220,105,92,41,55,46,245,40,244,
	102,143,54, 65,25,63,161, 1,216,80,73,209,76,132,187,208, 89,18,169,200,196,
	135,130,116,188,159,86,164,100,109,198,173,186, 3,64,52,217,226,250,124,123,
	5,202,38,147,118,126,255,82,85,212,207,206,59,227,47,16,58,17,182,189,28,42,
	223,183,170,213,119,248,152, 2,44,154,163, 70,221,153,101,155,167, 43,172,9,
	129,22,39,253, 19,98,108,110,79,113,224,232,178,185, 112,104,218,246,97,228,
	251,34,242,193,238,210,144,12,191,179,162,241, 81,51,145,235,249,14,239,107,
	49,192,214, 31,181,199,106,157,184, 84,204,176,115,121,50,45,127, 4,150,254,
	138,236,205,93,222,114,67,29,24,72,243,141,128,195,78,66,215,61,156,180
];

	
MakeDoublePermutation :: () -> [512] s32 {
    result: [512] s32;
    for 0..511  result[it] = PERMUTATION[it & 255];
    return result;
}

P :: #run MakeDoublePermutation();

NoiseFindConstantVector :: (permValue: s32) -> Vector2 {
	h := permValue & 3;
	if permValue == {
		case 0;
		return .{1.0, 1.0};
		case 1;
		return .{-1.0, 1.0};
		case 2;
		return .{-1.0, -1.0};
		case;
		return .{1.0, -1.0};
	}
}

NoiseFade :: (t: float) -> float {
	// And over here we do... uuuuuh, yeah
	return ((6 * t - 15) * t + 10) * t * t * t;
}

MakeNoise2D :: (x: float, y: float) -> float {
	truncX := (cast(s32)floor(x)) & 255;
	truncY := (cast(s32)floor(y)) & 255;
	xf : float = x - floor(x);
	yf : float = y - floor(y);

	topRight := Vector2.{xf-1.0, yf-1.0};
	topLeft := Vector2.{xf, yf-1.0};
	bottomRight := Vector2.{xf-1.0, yf};
	bottomLeft := Vector2.{xf, yf};


	// Select a value in the array for each of the 4 corners
	valueTopRight : s32 = P[P[truncX +1]+truncY+1];
	valueTopLeft : s32 = P[P[truncX]+truncY+1];
	valueBottomRight : s32 = P[P[truncX+1]+truncY];
	valueBottomLeft : s32 = P[P[truncX]+truncY];


	dotTopRight := dot(topRight, NoiseFindConstantVector(valueTopRight));
	dotTopLeft := dot(topLeft, NoiseFindConstantVector(valueTopLeft));
	dotBottomRight := dot(bottomRight, NoiseFindConstantVector(valueBottomRight));
	dotBottomLeft := dot(bottomLeft, NoiseFindConstantVector(valueBottomLeft));

	u := NoiseFade(xf);
	v := NoiseFade(yf);

	return lerp(lerp(dotBottomLeft, dotTopLeft, v), lerp(dotBottomRight, dotTopRight, v), u);
}


FractalBrownianMotion :: (x: float, y: float, numOctaves: s32) -> float{
	result := 0.0;
	amplitude := 1.0;
	frequency := 0.5;

	for octave : 0 .. numOctaves - 1 {
		n := amplitude * MakeNoise2D(x * frequency, y * frequency);
		result += n;
		
		amplitude *= 0.5;
		frequency *= 2.0;
	}

	return result;
}
