// mkicon crops the lighthouse art to its rounded-square card and writes a 1024 px PNG whose outside corners are
// transparent. Usage: go run ./tools/mkicon SRC.png OUT.png. Stdlib only; sips and iconutil make the .icns.
package main

import (
	"image"
	"image/color"
	"image/png"
	"math"
	"os"
)

func main() {
	f, err := os.Open(os.Args[1])
	if err != nil {
		panic(err)
	}
	src, err := png.Decode(f)
	if err != nil {
		panic(err)
	}
	// The card spans about x 262..1274, y 6..1018 of the 1536x1024 source: a 1012 px square centered on the scene.
	const x0, y0, side = 262, 6, 1012
	const out = 1024
	r := 0.19 * out // the card's own corner radius
	dst := image.NewNRGBA(image.Rect(0, 0, out, out))
	for y := 0; y < out; y++ {
		for x := 0; x < out; x++ {
			// coverage by 4x4 subsamples against the rounded rect
			cov := 0.0
			for sy := 0; sy < 4; sy++ {
				for sx := 0; sx < 4; sx++ {
					px, py := float64(x)+(float64(sx)+0.5)/4, float64(y)+(float64(sy)+0.5)/4
					if inside(px, py, out, r) {
						cov += 1.0 / 16
					}
				}
			}
			sx := x0 + x*side/out
			sy := y0 + y*side/out
			c := color.NRGBAModel.Convert(src.At(sx, sy)).(color.NRGBA)
			c.A = uint8(math.Round(cov * 255))
			dst.SetNRGBA(x, y, c)
		}
	}
	o, err := os.Create(os.Args[2])
	if err != nil {
		panic(err)
	}
	defer o.Close()
	if err := png.Encode(o, dst); err != nil {
		panic(err)
	}
}

func inside(x, y, s, r float64) bool {
	cx := math.Min(math.Max(x, r), s-r)
	cy := math.Min(math.Max(y, r), s-r)
	return math.Hypot(x-cx, y-cy) <= r
}
