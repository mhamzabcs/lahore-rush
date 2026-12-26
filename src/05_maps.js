/* =========================================================
   MAPS: track shape as [length m, turn deg] pieces (positive = left) + where the street furniture goes.
   Picked on the title screen; the page reloads to build the other city.
   ========================================================= */
const MAPS = {
  rahbar: {
    name: 'GULBERG → DHA RAHBAR', info: 'THE REAL DRIVE, TURN BY TURN · 8 KM', best: 4,
    // Every turn, junction, underpass, roundabout and the U-turn is life size; only the plain road between them is shortened (20 km -> 8 km).
    // Shape, side streets and names: (c) OpenStreetMap contributors (ODbL)
    credit: 'Route data © OpenStreetMap contributors',
    north: 167.9, // compass heading of the start line (0 = south, 90 = east), only used to draw the map north-up
    divided: true, // one-way carriageway, median at d = 0, oncoming traffic on its own carriageway beyond it
    curves: [
      [85, 0.5], [5, 3.6], [4, 6.8], [15, 42.1], [5, 7.8], [7, 4.5], [18, 4.3], [9, 7.5], [8, 6.5], [11, 2], [120, -0.5], [17, -2], [10, -2.2], [18, 4.2],
      [120, -0.7], [94, 0.3], [12, 5.1], [23, 16.1], [27, 9.2], [16, 3.1], [6, 4.9], [11, 14.1], [7, 3.7], [67, 1.1], [7, -3.3], [14, -17.6], [5, -1.2], [6, 4.6],
      [9, 9.3], [8, 2.8], [33, -9.4], [22, -6.8], [470, 0], [65, 0.3], [93, -1.4],
      [68, 1.7], [82, 1.3], [19, 2.6], [28, -1.3], [18, -5.7], [46, 2.4], [18, 2.5], [9, -2.3], [14, -11.8], [6, -0.7], [11, 3.7], [7, -2.4], [26, -19.1], [7, -6.2],
      [1, 1.1], [27, 77.5], [1, 1], [12, -8.2], [14, -1.8], [27, 1.3], [36, -1.3], [58, -0.1], [38, 0.6], [120, -0.1], [66, 1.1], [52, 0.5], [26, -3.1], [71, 0.8],
      [41, 0.6], [27, -4.4], [18, -1.6], [17, -4], [17, 1.1], [20, 6.7], [7, -1.7], [15, -8.7], [24, -6.2], [120, -0.3], [83, 0.7], [25, -1.1], [7, 2.9], [5, 5.9],
      [5, 10.4], [12, 31.5], [6, 11.5], [7, 8.3], [13, 10], [12, 15.7], [7, 3.6], [52, -1.3], [23, -2.1], [30, 0.7], [51, -0.1], [24, 2.7], [30, -0.8], [7, -4],
      [14, -16.5], [8, -3.4], [49, -0.6], [71, -0.2], [18, -0.8], [71, 1.9], [18, -4.5], [24, 2.1], [49, 0.8], [21, 1.7], [26, -0.6], [19, 6.6], [10, -1.3], [16, -6.7],
      [25, 0.1], [26, 4.1], [21, 8.4], [29, 17.7], [39, 6.9], [34, 9.4], [15, -0.4], [6, -4.2], [5, -8.1], [2, -4.3], [40, -139.1], [3, -6.4], [7, -10.4], [6, -4],
      [19, -3.7], [31, -9.2], [36, -1.7], [10, -5.2], [25, -17.1], [24, -7.2], [56, -6.8], [14, -9.9], [6, 0.6], [12, 6.8], [17, 2.9], [9, 7], [8, 5.9], [8, 0.4],
      [9, -1.8], [5, 3.2], [7, 10.9], [21, 35], [8, 9.6], [14, 9.2], [13, 16.6], [7, 3.8], [56, 3.5], [22, 3.5], [63, -0.9], [21, -3.4], [100, 0.7], [22, 2.7],
      [120, 0.8], [83, 1], [35, 5.3], [55, 1.4], [30, 2], [120, -0.3], [50, -0.9], [32, -1.2], [40, 2.3], [24, -0.9], [78, 0.9], [101, -0.6], [103, 0.9], [24, 3],
      [35, 7.8], [27, 12.3], [23, 4.4], [41, 1.4], [55, 3], [61, 0.9], [76, 1.3], [64, -0.7], [33, -3.9], [8, -6.1], [17, -20.6], [7, -3.8], [28, -2.1], [21, -6.8],
      [14, 0.6], [18, 2.5], [44, -0.1], [120, 0.8], [51, 1.5], [24, 8.3], [10, -1.5], [14, -5.1], [11, 2.2], [17, 3.3], [27, 0], [18, 1.3], [15, 0.2], [45, 0],
      [32, 1.4], [31, -0.9], [11, -4.9], [17, -9.7], [14, -2.7], [11, 1.3], [3, 2], [29, 82.8], [3, 1], [15, -9.6], [10, -0.4], [21, 3.1], [97, -3], [27, 1.5],
      [33, -1.7], [21, 7.8], [11, 1.354], [31, 0], [31, 55.505], [65, -137.623], [31, 55.505], [32, 0], [11, 1.459], [91, -0.4], [83, -2.5], [32, -1.7], [120, 0.6], [39, -1.2],
      [120, 0.4], [39, 0.249], [33, 0], [31, 55.505], [41, -86.497], [31, 55.505], [34, 0], [35, -0.963], [39, -0.2], [120, 0.3], [120, 0], [94, 0.4], [5, 2.8], [1, 1.2],
      [21, 60.3], [2, 3], [6, 2.9], [30, -0.3], [22, -2.7], [18, 0.7], [1, 0.4], [31, 88.8], [14, 1.1], [120, 0], [113, 0],
    ],
    // closed-off side streets: [s, side (1 left, -1 right), direction relative to the road (positive = left), width, name]
    arms: [
      [93, -1, -5, 14], [261, -1, -85, 8], [320, 1, 89, 8], [397, -1, -91, 8, 'JAM-E-SHIREEN PARK ROAD'], [409, 1, 91, 8], [573, 1, 137, 8, 'PAF HOUSING COMPLEX'],
      [583, -1, -149, 13, 'MAIN BOULEVARD GULBERG'], [644, -1, -175, 26, 'MAIN BOULEVARD'], [675, 1, 96, 11], [1013, 1, 90, 25, 'FEROZEPUR ROAD'], [1013, -1, -90, 25, 'FEROZEPUR ROAD'], [1228, 1, 90, 12], [1228, -1, -90, 12], [1318, -1, -88, 8, 'GARDEN TOWN'], [1426, 1, 47, 11, 'SALMAN SARWAR SHAHEED RD'], [1459, -1, -88, 8],
      [1538, 1, 74, 8, 'BARKAT MARKET'], [1649, 1, 91, 8], [1660, -1, -86, 8], [1799, -1, -26, 27, 'KHAYABAN-E-JAMIA PUNJAB'], [1980, 1, 92, 11, 'SHER SHAH ROAD'], [2101, 1, 89, 11, 'KIRAMAT ROAD'],
      [2167, -1, -89, 8], [2182, 1, 89, 8], [2274, 1, 92, 25, 'MAJOR SHOAIB ROAD'], [2356, 1, 89, 11, 'CAPTAIN MUSHTAQ ROAD'], [2501, -1, -92, 11], [2512, 1, 82, 29, 'ABUL HASSAN ISFAHANI ROAD'],
      [2633, 1, 87, 11], [2667, -1, -91, 8], [2715, 1, 95, 8], [2789, -1, -111, 27, 'MAULANA SHAUKAT ALI ROAD'], [2851, 1, 84, 8], [3006, -1, -117, 11],
      [3008, 1, 85, 11, 'MILAAD STREET'], [3094, 1, 90, 8], [3213, 1, 92, 27, 'QAZI MUHAMMAD ISA ROAD'], [3309, -1, -100, 8], [3315, 1, 92, 11], [3422, 1, 91, 8],
      [3524, 1, 94, 8], [3683, 1, 43, 12], [3724, 1, 180, 12], [3829, 1, 92, 25, 'MALIK TUFAIL ROAD'], [3920, 1, 50, 8], [4006, -1, -13, 14, 'MAULANA SHAUKAT ALI ROAD'], [4157, 1, 121, 8],
      [4160, -1, -58, 25], [4261, 1, 40, 12, 'GHAZAN ROAD'], [4263, -1, -92, 11], [4335, 1, 98, 12, 'GHAZAN ROAD'], [4414, -1, -91, 8], [4472, 1, 78, 11],
      [4503, -1, -94, 8], [4568, 1, 94, 8], [4598, -1, -87, 8], [4675, 1, 89, 25], [4744, -1, -91, 25], [4760, 1, 83, 8],
      [4866, 1, 90, 25, 'BAIG ROAD'], [4957, 1, 97, 11, 'AL-MANSOOR ROAD'], [5012, -1, -116, 25, 'SAMSANI ROAD'], [5033, 1, 62, 25, 'SHADEWAL ROAD'], [5089, -1, -108, 12, 'JOHAR TOWN MAIN BOULEVARD'], [5122, 1, 95, 8],
      [5169, -1, -129, 11], [5278, -1, -81, 8], [5311, 1, 92, 8], [5506, 1, 52, 25, 'NAZARIA-E-PAKISTAN AVENUE'], [5506, -1, -136, 25], [5645, -1, -100, 11, 'AIRLINE BOULEVARD'], [5696, 1, 86, 25], [5810, -1, -90, 8, 'SAMAD SHAH ROAD'],
      [5895, 1, 51, 11, 'ABBASEEN AVENUE'], [5926, -1, -84, 29, 'ABDUL SATTAR EDHI ROAD'], [6092, -1, -89, 8, 'NASHEMAN-E-IQBAL'], [6092, 1, 85, 8, 'NASHEMAN-E-IQBAL'], [6222, 1, 76, 11, 'TARBELA AVENUE'], [6306, 1, 89, 8],
      [6325, -1, -34, 13, 'JINNAH AVENUE'], [6494, -1, -109, 8], [6858, -1, -92, 8], [6876, 1, 88, 8], [6949, -1, -89, 8, 'AYAAN STREET'],
      [7101, 1, 93, 8], [7140, -1, -77, 8, 'SHAHEEN GRINDING ROAD'], [7260, 1, 90, 8], [7822, 1, 71, 8], [7898, -1, -29, 24, 'PINE AVENUE'],
      [7954, 1, 91, 8], [7995, -1, -17, 10],
    ],
    // corners that get neon arrows, a sign beforehand and a sat-nav prompt: [s from, s to, L / R / U / O (roundabout), onto]
    turns: [
      [88, 135, 'L', 'ALI ZAIB ROAD'], [585, 660, 'L', 'MAIN BOULEVARD'], [1800, 1850, 'L', 'USMANI ROAD'], [2765, 2815, 'L', 'SHAUKAT ALI ROAD'],
      [3672, 3722, 'U', 'SHAUKAT ALI ROAD'], [4000, 4066, 'L', 'KHAYABAN-E-FIRDOUSI'], [6611, 6726, 'O', 'PINE AVENUE'], [7338, 7429, 'O', 'PINE AVENUE'], [7878, 7922, 'L', 'DHA RAHBAR'], [7980, 8022, 'L', 'PHASE 1'],
    ],
    oneWay: [[3422, 4030]], // the other carriageway is somewhere else: the U-turn's two legs
    under: [[812, 1314, 66, -5.6]], // underpass: [from, to, ramp length, depth]; Kalma Chowk, down once and up once
    bridges: [[5315, 5645, 112, 7], [6992, 7097, 42, 2.4]], // [from, to, ramp length, height]; Khayaban-e-Jinnah flyover, Pine Avenue bridge
    // roundabouts: [start of the swing in, its length, metres round the island, other exits as [direction from the way in, width, name]]
    rings: [[6611, 31, 65, [[41, 25, 'VALENCIA TOWN MAIN BOULEVARD']]], [7338, 31, 41, [[76, 25, 'ALI AKBAR ROAD'], [-65, 25, 'ALI AKBAR ROAD']]]],
    deck: [3491, 3666], // flyover between the two legs of the U-turn: touches down at the first, passes over the U-turn after the second
    places: [
      [0, 'FIRDOUS MARKET', 'GULBERG III'], [150, 'ALI ZAIB ROAD', 'GULBERG III'], [665, 'MAIN BOULEVARD', 'TOWARDS KALMA CHOWK'], [860, 'KALMA CHOWK', 'UNDERPASS'], [1300, 'GARDEN TOWN', 'MAIN BOULEVARD'],
      [1545, 'BARKAT MARKET', 'GARDEN TOWN'], [1860, 'USMANI ROAD', 'FAISAL TOWN'], [2825, 'SHAUKAT ALI ROAD', 'TOWNSHIP'], [3190, 'QAZI ISA ROAD', 'SHAUKAT ALI ROAD'], [4085, 'KHAYABAN-E-FIRDOUSI', 'JOHAR TOWN'],
      [4790, 'SPORTS COMPLEX', 'JOHAR TOWN'], [5310, 'KHAYABAN-E-JINNAH', 'FLYOVER'], [5900, 'EDHI ROAD', 'KHAYABAN-E-JINNAH'], [6205, 'TARBELA AVENUE', 'WAPDA TOWN'], [6640, 'VALENCIA TOWN', 'ROUNDABOUT'], [6760, 'PINE AVENUE', 'VALENCIA TOWN'],
      [7365, 'ALI AKBAR ROAD', 'ROUNDABOUT'], [7930, 'DHA RAHBAR', 'PHASE 1'],
    ],
    signs: [
      { s: 820, l1: 'KALMA CHOWK', l2: 'GARDEN TOWN' }, { s: 1480, l1: 'BARKAT MARKET', l2: 'USMANI ROAD' }, { s: 3120, l1: 'JOHAR TOWN', l2: 'U-TURN AHEAD' },
      { s: 4640, l1: 'WAPDA TOWN', l2: 'KHAYABAN-E-JINNAH' }, { s: 5230, l1: 'WAPDA TOWN', l2: 'VALENCIA TOWN' },
    ],
    flyovers: [], bulbs: [180, 1590, 2110, 4700], halts: [440, 1405, 2230, 3160, 4900, 5760],
    lights: [625, 2495, 3195, 4245, 4655, 4850, 5015, 5910], zebra: [235, 470, 1440, 1700, 2070, 2250, 2488, 2900, 3188, 3300, 4225, 4440, 4650, 4845, 5010, 5200, 5905, 6195, 6480, 6850, 7250, 7800],
    suburb: 6215, // mostly villas with garden walls instead of shops from here on
    gate: { s: 7945, main: 'DHA RAHBAR', sub: 'PHASE 1 · WELCOME' },
    ads: { 2: ['MEGA SALE 50%', 'BARKAT MARKET · THIS WEEK'], 4: ['NIGHT RUN 2026', 'REGISTER AT FIRDOUS MARKET'], 6: ['VILLAS TO RENT', 'PINE AVENUE · CALL TODAY'] },
  },
  city: {
    name: 'OLD CITY', info: 'MALL ROAD TO LAHORE FORT · 2.2 KM', north: 0,
    curves: [
      [80, 0], [70, 18], [90, 0], [70, -32], [120, 0], [80, 30], [70, 0], [80, 28], [120, 0],
      [90, -38], [110, 0], [80, -30], [100, 0], [90, 34], [70, 0], [90, 36], [120, 0], [80, -42],
      [100, 0], [70, -26], [110, 0], [80, 22], [70, 0], [90, -32], [100, 0], [60, 18], [80, 0],
    ],
    places: [],
    signs: [{ s: 420, l1: 'MALL ROAD', l2: 'GULBERG' }, { s: 1010, l1: 'MINAR-E-PAKISTAN', l2: 'IQBAL PARK' }, { s: 1740, l1: 'LAHORE FORT', l2: 'OLD CITY' }],
    flyovers: [640, 1560], bulbs: [60, 290, 540, 800, 1080, 1330, 1780, 2010], lights: [420, 980, 1540, 2100], halts: [610, 1395, 1985],
    zebra: [170, 440, 720, 1000, 1280, 1560, 1840, 2110],
    minar: 1286,
  },
};
const MAP_ID = (() => {
  let id = location.hash.slice(1);
  if (!Object.hasOwn(MAPS, id)) try { id = localStorage.getItem('lahoreRushMap'); } catch (e) { /* storage may be blocked on file:// */ }
  return id && Object.hasOwn(MAPS, id) ? id : 'rahbar';
})();
const MAP = MAPS[MAP_ID];
function pickMap(id) {
  if (id === MAP_ID) return;
  try { localStorage.setItem('lahoreRushMap', id); } catch (e) { /* the hash still carries it */ }
  location.hash = id; location.reload();
}
