options gen2

require audio

struct ConvReverbQualityEnum {
    a : int
}

[export]
def main() {
    let quality = ConvReverbQuality.medium
    print("{int(quality)} {ConvReverbQualityEnum(a = 1).a}\n")
}
