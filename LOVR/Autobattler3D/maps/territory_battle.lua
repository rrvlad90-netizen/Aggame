-- Создаёт маршрут наступления по центру между двумя базами.
local function makeCenterRoute(id, direction)
  return {
    id = id,
    name = 'Center Route',
    width = 28,
    endpoint = { x = 0, z = 210 * direction },
    points = {
      { x = 0, z = -145 * direction },
      { x = 0, z = -70 * direction },
      { x = 0, z = 0 },
      { x = 0, z = 70 * direction },
      { x = 0, z = 145 * direction },
      { x = 0, z = 210 * direction }
    }
  }
end

return {
  id = 'territory_battle',
  name = 'Territory Battle',

 description = 'Push through the center and destroy the enemy altar.',

  laneHalfWidth = 32,

  rallyAltars = {
    allies = 'player_altar',
    enemies = 'enemy_altar'
  },

  preview = nil,
  victoryCondition = 'altar',

  music = {
    path =
      'music/fortress_battle.mp3',

    volume = .35,
    loop = true
  },

  economy = {
    startingGold = 1000,
    incomeAmount = 25,
    incomeInterval = 1.2
  },

  field = {
    width = 144, --360,
    length = 480,

    floorY = 0,
    floorThickness = .2,

    terrain = {
      enabled = true,
      cellSize = 4,
      hills = {}
    },

    ground = {
      texture =
        'textures/GRASS1.png',

      tileSize = 24,
      visualWidth = 900,
      visualLength = 1200
    },

    sky = {
      texture =
        'textures/SKY1.png',

      radius = 500,
      alpha = 1
    }
  },

  squads = {
    player = {
      slot = 'light_infantry',
      groups = {
        { count = 30, x = 0, z = 170 }
      }
    },

    enemy = {
      slot = 'light_infantry',
      groups = {
        { count = 30, x = 0, z = -170 }
      }
    }
  },

  buildings = {
    {
      id = 'player_altar',
      side = 'player',
      type = 'altar',
      x = 0,
      z = 210,
      yaw = math.pi,
      built = true,
      routeId = 'player_center',
      spawnX = 0,
      spawnZ = 128
    },
    {
      id = 'player_barracks',
      side = 'player',
      type = 'barracks',
      x = -48,
      z = 192,
      yaw = math.pi,
      built = false,
      routeId = 'player_center',
      spawnX = -48,
      spawnZ = 128
    },
    {
      id = 'player_tower',
      side = 'player',
      type = 'tower',
      x = 48,
      z = 188,
      yaw = math.pi,
      built = false,
      routeId = 'player_center'
    },
    {
      id = 'enemy_altar',
      side = 'enemy',
      type = 'altar',
      x = 0,
      z = -210,
      yaw = 0,
      built = true,
      routeId = 'enemy_center',
      spawnX = 0,
      spawnZ = -128
    },
    {
      id = 'enemy_barracks',
      side = 'enemy',
      type = 'barracks',
      x = 48,
      z = -192,
      yaw = 0,
      built = false,
      routeId = 'enemy_center',
      spawnX = 48,
      spawnZ = -128
    },
    {
      id = 'enemy_tower',
      side = 'enemy',
      type = 'tower',
      x = -48,
      z = -188,
      yaw = 0,
      built = false,
      routeId = 'enemy_center'
    }
  },

  routes = {
    player = {
      makeCenterRoute('player_center', -1)
    },
    enemy = {
      makeCenterRoute('enemy_center', 1)
    }
  },

enemyAI = {
    enabled = true,
    useEconomy = true,
    decisionInterval = 1.5,

    -- Защита главной базы.
    baseDefenseRadius = 75,
    baseDefenseTriggerRadius = 35,
    baseDefenseSpread = 8,

    -- Расстановка отрядов внутри центральной линии.
    attackLaneSpacing = 5,
    attackLaneMergeDistance = 12,

    saveForBuildings = true,
    minimumArmyBeforeSaving = 3,

    attackArmy = {
      light_infantry = 3,
      archer = 3,
      cavalry = 2
    },
	
	minimumAttackSquads = 4,

    economy = {
      startingGold = 1800,
      incomeAmount = 30,
      incomeInterval = 1
    },

    routes = {
      { id = 'enemy_center', baseScore = 10 }
    },

    composition = {
      { slot = 'light_infantry', weight = 3 },
      { slot = 'archer', weight = 2 },
      { slot = 'cavalry', weight = 1.2 },
      { slot = 'giant1', weight = 0.8 },
      { slot = 'catapult', weight = 0.6 }
    }
  },

  decors = {}
}