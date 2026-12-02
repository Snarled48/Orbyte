.pragma library
// Bound segmentation work even when input is one unusually large grapheme.
var MAX_RAW_CODE_UNITS = 16384

function codePointAt(value, offset) {
    var first = value.charCodeAt(offset)
    if (first >= 0xd800 && first <= 0xdbff && offset + 1 < value.length) {
        var second = value.charCodeAt(offset + 1)
        if (second >= 0xdc00 && second <= 0xdfff) {
            return {
                value: 0x10000 + ((first - 0xd800) << 10) +
                       (second - 0xdc00),
                length: 2
            }
        }
    }

    return { value: first, length: 1 }
}

function codePointBefore(value, offset) {
    var last = value.charCodeAt(offset - 1)
    if (last >= 0xdc00 && last <= 0xdfff && offset > 1) {
        var first = value.charCodeAt(offset - 2)
        if (first >= 0xd800 && first <= 0xdbff)
            return 0x10000 + ((first - 0xd800) << 10) + (last - 0xdc00)
    }

    return last
}

function isGraphemeExtend(codePoint) {
    return (codePoint >= 0x0300 && codePoint <= 0x036f) ||
           (codePoint >= 0x0483 && codePoint <= 0x0489) ||
           (codePoint >= 0x0591 && codePoint <= 0x05bd) ||
           codePoint === 0x05bf ||
           (codePoint >= 0x05c1 && codePoint <= 0x05c2) ||
           (codePoint >= 0x05c4 && codePoint <= 0x05c5) ||
           (codePoint >= 0x0610 && codePoint <= 0x061a) ||
           (codePoint >= 0x064b && codePoint <= 0x065f) ||
           codePoint === 0x0670 ||
           (codePoint >= 0x06d6 && codePoint <= 0x06ed) ||
           (codePoint >= 0x1ab0 && codePoint <= 0x1aff) ||
           (codePoint >= 0x1dc0 && codePoint <= 0x1dff) ||
           (codePoint >= 0x20d0 && codePoint <= 0x20ff) ||
           (codePoint >= 0xfe00 && codePoint <= 0xfe0f) ||
           (codePoint >= 0xfe20 && codePoint <= 0xfe2f) ||
           (codePoint >= 0x1f3fb && codePoint <= 0x1f3ff) ||
           (codePoint >= 0xe0020 && codePoint <= 0xe007f) ||
           (codePoint >= 0xe0100 && codePoint <= 0xe01ef)
}

function isRegionalIndicator(codePoint) {
    return codePoint >= 0x1f1e6 && codePoint <= 0x1f1ff
}

function truncateFallback(value, maxGraphemes, dropLast) {
    var graphemes = []
    var offset = 0
    var joinNext = false
    var regionalIndicatorCount = 0

    while (offset < value.length) {
        var character = codePointAt(value, offset)
        var segment = value.slice(offset, offset + character.length)
        offset += character.length

        if (graphemes.length === 0) {
            graphemes.push(segment)
            joinNext = character.value === 0x200d
            regionalIndicatorCount =
                isRegionalIndicator(character.value) ? 1 : 0
            continue
        }

        var lastIndex = graphemes.length - 1
        if (isGraphemeExtend(character.value)) {
            graphemes[lastIndex] += segment
            continue
        }

        if (character.value === 0x200d) {
            graphemes[lastIndex] += segment
            joinNext = true
            regionalIndicatorCount = 0
            continue
        }

        if (joinNext) {
            graphemes[lastIndex] += segment
            joinNext = false
            regionalIndicatorCount = 0
            continue
        }

        if (isRegionalIndicator(character.value)) {
            if (regionalIndicatorCount === 1) {
                graphemes[lastIndex] += segment
                regionalIndicatorCount = 0
            } else {
                if (graphemes.length >= maxGraphemes)
                    break
                graphemes.push(segment)
                regionalIndicatorCount = 1
            }
            continue
        }

        regionalIndicatorCount = 0
        if (graphemes.length >= maxGraphemes)
            break
        graphemes.push(segment)
    }

    if (dropLast)
        graphemes.pop()
    return graphemes.join("")
}

function cutContinuesGrapheme(value, offset) {
    if (offset >= value.length)
        return false

    var next = codePointAt(value, offset).value
    var previous = codePointBefore(value, offset)
    if (isGraphemeExtend(next) || next === 0x200d || previous === 0x200d ||
            (previous === 0x000d && next === 0x000a))
        return true

    if (!isRegionalIndicator(next))
        return false

    var trailingRegionalIndicators = 0
    var index = offset
    while (index > 0) {
        var character = codePointBefore(value, index)
        if (!isRegionalIndicator(character))
            break
        trailingRegionalIndicators += 1
        index -= character > 0xffff ? 2 : 1
    }
    return trailingRegionalIndicators % 2 === 1
}

function dropLastGrapheme(value) {
    if (typeof Intl !== "undefined" &&
            typeof Intl.Segmenter === "function" &&
            typeof Symbol !== "undefined" &&
            Symbol.iterator) {
        var iterator = new Intl.Segmenter(
            undefined, { granularity: "grapheme" }
        ).segment(value)[Symbol.iterator]()
        var lastStart = 0
        var next
        while (!(next = iterator.next()).done)
            lastStart = next.value.index
        return value.slice(0, lastStart)
    }

    return truncateFallback(value, Infinity, true)
}

function truncateGraphemes(value, maxGraphemes) {
    if (typeof value !== "string")
        return ""

    var limit = Math.floor(Number(maxGraphemes))
    if (!isFinite(limit) || limit <= 0)
        return ""

    var input = value
    if (input.length > MAX_RAW_CODE_UNITS) {
        input = input.slice(0, MAX_RAW_CODE_UNITS)
        var last = input.charCodeAt(input.length - 1)
        if (last >= 0xd800 && last <= 0xdbff)
            input = input.slice(0, -1)
        if (cutContinuesGrapheme(value, input.length))
            input = dropLastGrapheme(input)
    }

    if (typeof Intl !== "undefined" &&
            typeof Intl.Segmenter === "function" &&
            typeof Symbol !== "undefined" &&
            Symbol.iterator) {
        var segments = new Intl.Segmenter(
            undefined, { granularity: "grapheme" }
        ).segment(input)
        var iterator = segments[Symbol.iterator]()
        var result = ""

        for (var index = 0; index < limit; ++index) {
            var next = iterator.next()
            if (next.done)
                return input
            result += next.value.segment
        }

        return iterator.next().done ? input : result
    }

    return truncateFallback(input, limit)
}
