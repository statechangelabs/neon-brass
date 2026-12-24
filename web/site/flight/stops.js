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
				0.6039,
				0.3059
			],
			"sun_energy": 4.4,
			"height": 19,
			"from": 297,
			"sky": [
				0.3647,
				0.4,
				0.6824
			],
			"sky_energy": 0.62,
			"air": [
				0.4784,
				0.3098,
				0.3373
			],
			"lamps": 0.85,
			"rain": 0,
			"haze": 0.3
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
				0.6427,
				0.5847
			],
			"sun_energy": 2.645,
			"height": 35.2,
			"from": 230.85,
			"sky": [
				0.34,
				0.3982,
				0.6365
			],
			"sky_energy": 0.5885,
			"air": [
				0.2825,
				0.2057,
				0.2491
			],
			"lamps": 0.9175,
			"rain": 0.0675,
			"haze": 0.2775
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
			1178,
			46,
			408,
			492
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
			1178,
			46,
			408,
			560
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
			21.873,
			9.797
		],
		"dist": 21,
		"cut": [
			330,
			110,
			720,
			500
		],
		"light": {
			"sun": [
				0.9329,
				0.7247,
				0.5215
			],
			"sun_energy": 3.51,
			"height": 29,
			"from": 80.9,
			"sky": [
				0.4847,
				0.5827,
				0.8604
			],
			"sky_energy": 0.845,
			"air": [
				0.7623,
				0.5823,
				0.5028
			],
			"lamps": 0.43,
			"rain": 0.165,
			"haze": 0.335
		},
		"then": {
			"sun": [
				1,
				0.6824,
				0.3686
			],
			"sun_energy": 4.8,
			"height": 20,
			"from": 62,
			"sky": [
				0.4706,
				0.5804,
				0.9333
			],
			"sky_energy": 0.8,
			"air": [
				0.9176,
				0.6353,
				0.4863
			],
			"lamps": 0.25,
			"rain": 0,
			"haze": 0.2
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
				0.6824,
				0.3686
			],
			"sun_energy": 4.8,
			"height": 20,
			"from": 62,
			"sky": [
				0.4706,
				0.5804,
				0.9333
			],
			"sky_energy": 0.8,
			"air": [
				0.9176,
				0.6353,
				0.4863
			],
			"lamps": 0.25,
			"rain": 0,
			"haze": 0.2
		}
	}
];
