export const NUMBER_VALUES = Object.freeze(Array.from({ length: 11 }, (_, index) => index));
const NUMBER_NAMES = Object.freeze(['零', '一', '二', '三', '四', '五', '六', '七', '八', '九', '十']);

export const numberName = number => NUMBER_NAMES[number] ?? '';
