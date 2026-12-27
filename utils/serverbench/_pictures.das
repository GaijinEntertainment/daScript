options gen2
options indenting = 4

module _pictures shared public

//! The pictures the benches send. They are drawn, so a run needs no file, and no two hold the same small marks, so a server has none of
//! a run's pictures from an earlier one: each is encoded.

require stbimage/stbimage_boost
require daslib/base64
require daslib/random
require daslib/strings_boost
require strings
require math

struct BenchPicture {
    url : string        //! a `data:` URL, a PNG
    color : string      //! of the large square in its middle
}

let PICTURE_ASK = "What color is the large square in the middle of the picture? Answer with the color's name only."

let private COLORS = fixed_array("red", "green", "blue", "yellow")
let private PAINTS = fixed_array(0xff2020e0, 0xff30a030, 0xffe04020, 0xff20e0f0)     // alpha, blue, green, red
let private PAPER = 0xfff0f0f0
let private MARK = 0xff808080
let private MARKS = 24

let private WORD_ENDS = " \t\r\n.,;:!?()[]<>\"'`*_~/\\|&+=-"

//! the pictures' colors `text` names, each as a word of its own: "predicted" names none
def colors_named(text : string) : array<string> {
    var inscope words <- split_by_chars(to_lower(text), WORD_ENDS)
    return <- [for (c in COLORS); c; where find_index(words, c) >= 0]
}

//! `marks_seed` places the small marks; `color` counts through the colors, one after another
def bench_picture(width, height, marks_seed, color : int) : BenchPicture {
    var seed = random_seed(marks_seed)
    var inscope img <- make_image(width, height, 4)
    img->fill_rect(0, 0, width, height, PAPER)
    let step = max(min(width, height) / 32, 1)
    for (_ in range(MARKS)) {
        let x = random_big_int(seed) % width
        let y = random_big_int(seed) % height
        img->fill_rect(x, y, step, step, MARK)
    }
    let side = min(width, height) / 2
    let at = color % length(COLORS)
    img->fill_rect((width - side) / 2, (height - side) / 2, side, side, PAINTS[at])
    var inscope png : array<uint8>
    img->encode("png", png)
    return BenchPicture(url = "data:image/png;base64,{base64_encode(png)}", color = COLORS[at])
}
