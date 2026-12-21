#import "Basic";
#import "Math";


magnitude :: (v: Vector2) -> float {
    return sqrt(v.x * v.x + v.y * v.y);
}

magnitude_sqr :: (v: Vector2) -> float {
    return v.x * v.x + v.y * v.y;
}

magnitude_sqr :: (v: Vector3) -> float {
    return v.x * v.x + v.y * v.y + v.z * v.z;
}

magnitude :: (v: Vector3) -> float {
    return sqrt(v.x * v.x + v.y * v.y + v.z * v.z);
}

// Skips calculating the length when you maybe already did that
normalize_known_length :: (v: Vector3, m: float) -> Vector3 {
	return .{v.x / m, v.y / m, v.z / m};
}

RotateVec2 :: (vec: Vector3, degrees: float) -> Vector3 {
	length := magnitude(vec);
	newX := vec.x * cos(degrees * DEG_TO_RAD) - vec.y * sin(degrees * DEG_TO_RAD);
	newY := vec.x * sin(degrees * DEG_TO_RAD) - vec.y * cos(degrees * DEG_TO_RAD);
	return Vector3.{newX, newY, vec.z};
}

approximately_equal :: (a: Vector3, b: Vector3, epsilon: float = 0.0001) -> bool {
    return abs(a.x - b.x) < epsilon && abs(a.y - b.y) < epsilon && abs(a.z - b.z) < epsilon;
}
