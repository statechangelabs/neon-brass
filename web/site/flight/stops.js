// Written by web/flight/pack.mjs from web/flight/plan.json and the poses the pictures were taken from.
export const STOPS = [
	{
		"free": true,
		"el": ".hero",
		"at": [
			50,
			52
		],
		"dist": 33,
		"distTall": 36,
		"pitch": 40,
		"yaw": 27,
		"lift": -0.02,
		"light": {
			"sun": [
				1,
				0.4902,
				0.2353
			],
			"sun_energy": 4.6,
			"height": 16,
			"from": 297,
			"sky": [
				0.3529,
				0.298,
				0.6824
			],
			"sky_energy": 0.66,
			"air": [
				0.4196,
				0.2392,
				0.3843
			],
			"lamps": 0.85,
			"rain": 0,
			"haze": 0.34
		}
	},
	{
		"name": "build",
		"at": [
			63.373,
			62.797
		],
		"dist": 21,
		"cut": [
			430,
			160,
			600,
			420
		],
		"light": {
			"sun": [
				0.8024,
				0.5802,
				0.5459
			],
			"sun_energy": 2.755,
			"height": 33.55,
			"from": 230.85,
			"sky": [
				0.3335,
				0.3421,
				0.6365
			],
			"sky_energy": 0.6105,
			"air": [
				0.2502,
				0.1668,
				0.2749
			],
			"lamps": 0.9175,
			"rain": 0.0675,
			"haze": 0.2995
		},
		"then": {
			"sun": [
				0.5608,
				0.6902,
				0.9255
			],
			"sun_energy": 0.5,
			"height": 55,
			"from": 150,
			"sky": [
				0.3098,
				0.3961,
				0.5804
			],
			"sky_energy": 0.55,
			"air": [
				0.0431,
				0.0784,
				0.1412
			],
			"lamps": 1,
			"rain": 0.15,
			"haze": 0.25
		}
	},
	{
		"name": "fight",
		"at": [
			36.635,
			17.36
		],
		"dist": 17,
		"cut": [
			500,
			110,
			600,
			500
		],
		"wide": [
			10,
			38,
			1080,
			608
		],
		"light": {
			"sun": [
				0.5412,
				0.6588,
				0.8627
			],
			"sun_energy": 0.4,
			"height": 60,
			"from": 150,
			"sky": [
				0.3725,
				0.4627,
				0.5882
			],
			"sky_energy": 0.75,
			"air": [
				0.0863,
				0.1333,
				0.1843
			],
			"lamps": 1,
			"rain": 1,
			"haze": 0.5
		}
	},
	{
		"name": "think",
		"at": [
			40.779,
			29.609
		],
		"dist": 21,
		"cut": [
			560,
			190,
			620,
			390
		],
		"light": {
			"sun": [
				0.5608,
				0.6902,
				0.9255
			],
			"sun_energy": 0.5,
			"height": 55,
			"from": 150,
			"sky": [
				0.3098,
				0.3961,
				0.5804
			],
			"sky_energy": 0.55,
			"air": [
				0.0431,
				0.0784,
				0.1412
			],
			"lamps": 1,
			"rain": 0.15,
			"haze": 0.25
		}
	},
	{
		"name": "order",
		"at": [
			45.188,
			36.342
		],
		"dist": 21,
		"cut": [
			620,
			320,
			540,
			322
		],
		"light": {
			"sun": [
				0.7226,
				0.7902,
				0.8902
			],
			"sun_energy": 0.5,
			"height": 51.25,
			"from": 131.25,
			"sky": [
				0.4656,
				0.5402,
				0.6628
			],
			"sky_energy": 0.85,
			"air": [
				0.3108,
				0.3637,
				0.4412
			],
			"lamps": 0.8875,
			"rain": 0.45,
			"haze": 0.55
		}
	},
	{
		"name": "replay",
		"at": [
			22.004,
			57.579
		],
		"dist": 19,
		"cut": [
			300,
			130,
			640,
			440
		],
		"light": {
			"sun": [
				0.9329,
				0.7796,
				0.571
			],
			"sun_energy": 3.58,
			"height": 29,
			"from": 80.9,
			"sky": [
				0.4902,
				0.6212,
				0.9071
			],
			"sky_energy": 0.803,
			"air": [
				0.7843,
				0.6839,
				0.5906
			],
			"lamps": 0.381,
			"rain": 0.165,
			"haze": 0.307
		},
		"then": {
			"sun": [
				1,
				0.7608,
				0.4392
			],
			"sun_energy": 4.9,
			"height": 20,
			"from": 62,
			"sky": [
				0.4784,
				0.6353,
				1
			],
			"sky_energy": 0.74,
			"air": [
				0.949,
				0.7804,
				0.6118
			],
			"lamps": 0.18,
			"rain": 0,
			"haze": 0.16
		}
	},
	{
		"free": true,
		"last": true,
		"el": ".landed",
		"at": [
			50,
			52
		],
		"dist": 33,
		"distTall": 36,
		"pitch": 40,
		"yaw": 27,
		"lift": -0.02,
		"light": {
			"sun": [
				1,
				0.7608,
				0.4392
			],
			"sun_energy": 4.9,
			"height": 20,
			"from": 62,
			"sky": [
				0.4784,
				0.6353,
				1
			],
			"sky_energy": 0.74,
			"air": [
				0.949,
				0.7804,
				0.6118
			],
			"lamps": 0.18,
			"rain": 0,
			"haze": 0.16
		}
	}
];
