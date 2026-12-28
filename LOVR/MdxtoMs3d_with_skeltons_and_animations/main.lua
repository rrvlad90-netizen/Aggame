local INPUT = 'MDX/footman.mdx'
local OUTPUT_DIR = [[D:\Converted]]

local FPS = 15
local SCALE = 1.0
local FLIP_V = false
local REVERSE_WINDING = true

-- Пути, записываемые внутрь MS3D.
-- Исходное имя BLP/TGA будет заменено
-- на PNG с тем же базовым именем.
local TEXTURE_PREFIX =
  'models/ms3d_test/textures/'

local TEXTURE_EXTENSION = '.png'
local DEFAULT_TEXTURE = 'none.png'

-- Если false, из исходного пути берётся
-- только имя файла без каталогов.
local KEEP_TEXTURE_DIRECTORIES = false

-- Ручная замена конкретной MDX-текстуры.
-- Индексы здесь начинаются с единицы.
local TEXTURE_OVERRIDES = {
  -- [1] = 'models/ms3d_test/body.png',
  -- [2] = 'models/ms3d_test/weapon.png'
}

-- Принудительный выбор слоя материала.
-- Индексы материалов и слоёв начинаются
-- здесь с единицы.
local MATERIAL_LAYER_OVERRIDES = {
  -- [1] = 2
}

-- Экспортируем только нужные игре клипы.
local EXPORT_SEQUENCES = {
nil
--  ['Attack -1'] = true,
--  ['Walk'] = true,
--  ['Death'] = true
}

local SKIP_GEOSETS = {
  -- geoset_01 = true
}


-- Binary reader ---------------------------------------------------------------

local Reader = {}
Reader.__index = Reader


function Reader.new(data)
  return setmetatable({
    data = data,
    pos = 1
  }, Reader)
end


function Reader:u8()
  local value =
    self.data:byte(self.pos)

  assert(
    value,
    'Unexpected end of file'
  )

  self.pos = self.pos + 1

  return value
end


function Reader:u16()
  local a, b =
    self.data:byte(
      self.pos,
      self.pos + 1
    )

  assert(
    b,
    'Unexpected end of file'
  )

  self.pos = self.pos + 2

  return a + b * 256
end


function Reader:u32()
  local a, b, c, d =
    self.data:byte(
      self.pos,
      self.pos + 3
    )

  assert(
    d,
    'Unexpected end of file'
  )

  self.pos = self.pos + 4

  return
    a +
    b * 256 +
    c * 65536 +
    d * 16777216
end


function Reader:i32()
  local value = self:u32()

  if value >= 0x80000000 then
    return value - 0x100000000
  end

  return value
end


function Reader:f32()
  local bits = self:u32()
  local sign = 1

  if bits >= 0x80000000 then
    sign = -1
    bits = bits - 0x80000000
  end

  local exponent =
    math.floor(
      bits / 0x800000
    )

  local mantissa =
    bits % 0x800000

  if exponent == 0 then
    return
      sign *
      mantissa *
      2^-149

  elseif exponent == 255 then
    if mantissa == 0 then
      return sign * math.huge
    end

    return 0 / 0
  end

  return
    sign *
    (
      1 +
      mantissa / 0x800000
    ) *
    2^(exponent - 127)
end


function Reader:tag()
  local value =
    self.data:sub(
      self.pos,
      self.pos + 3
    )

  assert(
    #value == 4,
    'Unexpected end of file'
  )

  self.pos = self.pos + 4

  return value
end


function Reader:fixedString(length)
  local value =
    self.data:sub(
      self.pos,
      self.pos + length - 1
    )

  assert(
    #value == length,
    'Unexpected end of file'
  )

  self.pos =
    self.pos + length

  return
    value:match('^[^%z]*')
end


function Reader:skip(bytes)
  self.pos =
    self.pos + bytes

  assert(
    self.pos <=
    #self.data + 1,
    'Unexpected end of file'
  )
end


-- Binary writer ---------------------------------------------------------------

local Writer = {}
Writer.__index = Writer


function Writer.new()
  return setmetatable({
    parts = {},
    size = 0
  }, Writer)
end


function Writer:bytes(value)
  self.parts[
    #self.parts + 1
  ] = value

  self.size =
    self.size + #value
end


function Writer:u8(value)
  self:bytes(
    string.char(
      value % 256
    )
  )
end


function Writer:u16(value)
  if value < 0 then
    value = value + 65536
  end

  self:bytes(string.char(
    value % 256,
    math.floor(value / 256) % 256
  ))
end


function Writer:u32(value)
  if value < 0 then
    value =
      value + 4294967296
  end

  self:bytes(string.char(
    value % 256,
    math.floor(value / 256) % 256,
    math.floor(value / 65536) % 256,
    math.floor(value / 16777216) % 256
  ))
end


function Writer:f32(value)
  local sign = 0

  if value < 0 then
    sign = 0x80000000
    value = -value
  end

  if value == 0 then
    self:u32(sign)
    return
  end

  local mantissa, exponent =
    math.frexp(value)

  exponent = exponent + 126

  local fraction

  if exponent <= 0 then
    exponent = 0

    fraction =
      math.floor(
        value / 2^-149 + .5
      )

  elseif exponent >= 255 then
    exponent = 255
    fraction = 0

  else
    fraction =
      math.floor(
        (
          mantissa * 2 - 1
        ) *
        0x800000 +
        .5
      )

    if fraction >= 0x800000 then
      fraction = 0
      exponent = exponent + 1
    end
  end

  self:u32(
    sign +
    exponent * 0x800000 +
    fraction
  )
end


function Writer:fixedString(
  value,
  length
)
  value =
    tostring(value or ''):
      sub(1, length - 1)

  self:bytes(
    value ..
    string.rep(
      '\0',
      length - #value
    )
  )
end


function Writer:result()
  return
    table.concat(self.parts)
end


-- Texture paths ---------------------------------------------------------------

local function getFileName(path)
  path =
    tostring(path or ''):
      gsub('\\', '/')

  return
    path:match('([^/]+)$')
    or path
end


local function replaceExtension(
  path,
  extension
)
  local withoutExtension =
    path:gsub(
      '%.[^./\\]+$',
      ''
    )

  return
    withoutExtension ..
    extension
end


local function convertTexturePath(
  texture,
  textureIndex
)
  local override =
    TEXTURE_OVERRIDES[
      textureIndex
    ]

  if override then
    return override
  end

  if
    not texture
    or texture.path == ''
  then
    return DEFAULT_TEXTURE
  end

  local path =
    texture.path:gsub(
      '\\',
      '/'
    )

  if not KEEP_TEXTURE_DIRECTORIES then
    path = getFileName(path)
  end

  path =
    replaceExtension(
      path,
      TEXTURE_EXTENSION
    )

  return
    TEXTURE_PREFIX ..
    path
end


-- MDX textures and materials --------------------------------------------------

local function parseTextureChunk(
  reader,
  finish
)
  local textures = {}

  while reader.pos + 267 < finish do
    textures[#textures + 1] = {
      replaceableId =
        reader:u32(),

      path =
        reader:fixedString(260),

      flags =
        reader:u32()
    }
  end

  reader.pos = finish

  return textures
end


local function parseLayer(reader)
  local start = reader.pos
  local size = reader:u32()
  local finish = start + size

  local layer = {
    filterMode = reader:u32(),
    flags = reader:u32(),
    textureId = reader:i32(),

    textureAnimationId =
      reader:i32(),

    coordId = reader:u32(),
    alpha = reader:f32()
  }

  reader.pos = finish

  return layer
end


local function parseMaterial(reader)
  local start = reader.pos
  local size = reader:u32()
  local finish = start + size

  local material = {
    priorityPlane =
      reader:i32(),

    flags =
      reader:u32(),

    layers = {}
  }

  local tag = reader:tag()

  assert(
    tag == 'LAYS',
    'Expected LAYS, got ' ..
    tostring(tag)
  )

  local layerCount =
    reader:u32()

  for _ = 1, layerCount do
    material.layers[
      #material.layers + 1
    ] = parseLayer(reader)
  end

  reader.pos = finish

  return material
end


local function parseMaterialChunk(
  reader,
  finish
)
  local materials = {}

  while reader.pos < finish do
    materials[
      #materials + 1
    ] = parseMaterial(reader)
  end

  reader.pos = finish

  return materials
end

-- MDX common parser -----------------------------------------------------------

local function expectTag(
  reader,
  expected
)
  local actual =
    reader:tag()

  assert(
    actual == expected,
    string.format(
      'Expected %s, got %s',
      expected,
      actual
    )
  )
end


local function readFloatArray(
  reader,
  expected,
  width
)
  expectTag(reader, expected)

  local count = reader:u32()
  local result = {}

  for index = 1, count do
    local value = {}

    for component = 1, width do
      value[component] =
        reader:f32()
    end

    result[index] = value
  end

  return result
end


local function readIntegerArray(
  reader,
  expected,
  width
)
  expectTag(reader, expected)

  local count = reader:u32()
  local result = {}

  for index = 1, count do
    if width == 1 then
      result[index] =
        reader:u8()

    elseif width == 2 then
      result[index] =
        reader:u16()

    else
      result[index] =
        reader:u32()
    end
  end

  return result
end


local function readAnimationTrack(
  reader,
  components
)
  local count = reader:u32()
  local interpolation =
    reader:u32()

  local track = {
    interpolation = interpolation,

    globalSequence =
      reader:u32(),

    keys = {}
  }

  for index = 1, count do
    local key = {
      time = reader:u32(),
      value = {}
    }

    for component = 1, components do
      key.value[component] =
        reader:f32()
    end

    if interpolation > 1 then
      key.inTan = {}
      key.outTan = {}

      for component = 1, components do
        key.inTan[component] =
          reader:f32()
      end

      for component = 1, components do
        key.outTan[component] =
          reader:f32()
      end
    end

    track.keys[index] = key
  end

  return track
end


local function parseNode(
  reader,
  finish
)
  local node = {
    name =
      reader:fixedString(80),

    tracks = {}
  }

  node.id = reader:u32()
  node.parent = reader:u32()
  node.flags = reader:u32()

  while reader.pos < finish do
    local tag = reader:tag()

    if tag == 'KGTR' then
      node.tracks.translation =
        readAnimationTrack(
          reader,
          3
        )

    elseif tag == 'KGRT' then
      node.tracks.rotation =
        readAnimationTrack(
          reader,
          4
        )

    elseif tag == 'KGSC' then
      node.tracks.scale =
        readAnimationTrack(
          reader,
          3
        )

    else
      error(
        'Unsupported node track: ' ..
        tostring(tag)
      )
    end
  end

  return node
end


local function parseNodeChunk(
  reader,
  finish,
  nodes,
  isBone
)
  while reader.pos < finish do
    local start = reader.pos
    local size = reader:u32()

    local nodeFinish =
      start + size

    assert(
      nodeFinish <= finish,
      'Invalid node size'
    )

    local node =
      parseNode(
        reader,
        nodeFinish
      )

    reader.pos = nodeFinish

    if isBone then
      node.geoset =
        reader:u32()

      node.geosetAnimation =
        reader:u32()

      node.isBone = true
    end

    nodes[node.id] = node
  end
end


local function parseSequenceChunk(
  reader,
  finish
)
  local sequences = {}

  while reader.pos + 131 < finish do
    local sequence = {
      name =
        reader:fixedString(80)
    }

    sequence.start = reader:u32()
    sequence.finish = reader:u32()
    sequence.moveSpeed = reader:f32()
    sequence.flags = reader:u32()
    sequence.rarity = reader:f32()
    sequence.syncPoint = reader:u32()

    -- Bounds radius, minimum
    -- и maximum extent.
    reader:skip(28)

    sequences[
      #sequences + 1
    ] = sequence
  end

  reader.pos = finish

  return sequences
end


local function parseGeoset(reader)
  local start = reader.pos
  local size = reader:u32()
  local finish = start + size

  local geoset = {}

  geoset.vertices =
    readFloatArray(
      reader,
      'VRTX',
      3
    )

  geoset.normals =
    readFloatArray(
      reader,
      'NRMS',
      3
    )

  readIntegerArray(
    reader,
    'PTYP',
    4
  )

  readIntegerArray(
    reader,
    'PCNT',
    4
  )

  geoset.indices =
    readIntegerArray(
      reader,
      'PVTX',
      2
    )

  geoset.vertexGroups =
    readIntegerArray(
      reader,
      'GNDX',
      1
    )

  geoset.matrixGroups =
    readIntegerArray(
      reader,
      'MTGC',
      4
    )

  geoset.matrixIndices =
    readIntegerArray(
      reader,
      'MATS',
      4
    )

  -- Индекс материала начинается
  -- в MDX с нуля.
  geoset.material =
    reader:u32()

  -- Selection group и flags.
  geoset.selectionGroup =
    reader:u32()

  geoset.selectionFlags =
    reader:u32()

  -- Общие границы geoset.
  reader:skip(28)

  local sequenceBounds =
    reader:u32()

  reader:skip(
    sequenceBounds * 28
  )

  geoset.uvs = {}

  if
    reader.pos < finish
    and reader.data:sub(
      reader.pos,
      reader.pos + 3
    ) == 'UVAS'
  then
    reader:skip(4)

    local setCount =
      reader:u32()

    for setIndex = 1, setCount do
      geoset.uvs[setIndex] =
        readFloatArray(
          reader,
          'UVBS',
          2
        )
    end
  end

  geoset.boneGroups = {}

  local matrixOffset = 1

  for groupIndex, matrixCount in ipairs(
    geoset.matrixGroups
  ) do
    local bones = {}

    for boneIndex = 1, matrixCount do
      bones[boneIndex] =
        geoset.matrixIndices[
          matrixOffset
        ]

      matrixOffset =
        matrixOffset + 1
    end

    geoset.boneGroups[
      groupIndex
    ] = bones
  end

  reader.pos = finish

  return geoset
end


local function parseMDX(data)
  local reader = Reader.new(data)

  assert(
    reader:tag() == 'MDLX',
    'Not an MDX file'
  )

  local model = {
    version = 800,
    geosets = {},
    sequences = {},
    nodes = {},
    pivots = {},
    textures = {},
    materials = {}
  }

  while reader.pos <= #data - 7 do
    local chunk = reader:tag()
    local size = reader:u32()
    local finish =
      reader.pos + size

    assert(
      finish <= #data + 1,
      'Invalid MDX chunk: ' ..
      tostring(chunk)
    )

    if chunk == 'VERS' then
      model.version =
        reader:u32()

      assert(
        model.version == 800,
        'Only MDX 800 is supported'
      )

    elseif chunk == 'SEQS' then
      model.sequences =
        parseSequenceChunk(
          reader,
          finish
        )

    elseif chunk == 'TEXS' then
      model.textures =
        parseTextureChunk(
          reader,
          finish
        )

    elseif chunk == 'MTLS' then
      model.materials =
        parseMaterialChunk(
          reader,
          finish
        )

    elseif chunk == 'GEOS' then
      while reader.pos < finish do
        model.geosets[
          #model.geosets + 1
        ] = parseGeoset(reader)
      end

    elseif chunk == 'BONE' then
      parseNodeChunk(
        reader,
        finish,
        model.nodes,
        true
      )

    elseif chunk == 'HELP' then
      parseNodeChunk(
        reader,
        finish,
        model.nodes,
        false
      )

    elseif chunk == 'PIVT' then
      local id = 0

      while reader.pos + 11 < finish do
        model.pivots[id] = {
          reader:f32(),
          reader:f32(),
          reader:f32()
        }

        id = id + 1
      end
    end

    reader.pos = finish
  end

  assert(
    #model.geosets > 0,
    'No geosets found'
  )

  assert(
    #model.sequences > 0,
    'No animations found'
  )

  assert(
    #model.materials > 0,
    'No materials found'
  )

  return model
end


-- Animation sampling ----------------------------------------------------------

local function copyVector(value)
  local result = {}

  for index = 1, #value do
    result[index] = value[index]
  end

  return result
end


local function normalizeQuaternion(q)
  local length =
    math.sqrt(
      q[1]^2 +
      q[2]^2 +
      q[3]^2 +
      q[4]^2
    )

  if length == 0 then
    return {
      0, 0, 0, 1
    }
  end

  return {
    q[1] / length,
    q[2] / length,
    q[3] / length,
    q[4] / length
  }
end


local function convertVectorToMS3D(
  value
)
  return {
    value[1],
    value[3],
    -value[2]
  }
end


local function multiplyQuaternion(a, b)
  return {
    a[4] * b[1] +
      a[1] * b[4] +
      a[2] * b[3] -
      a[3] * b[2],

    a[4] * b[2] -
      a[1] * b[3] +
      a[2] * b[4] +
      a[3] * b[1],

    a[4] * b[3] +
      a[1] * b[2] -
      a[2] * b[1] +
      a[3] * b[4],

    a[4] * b[4] -
      a[1] * b[1] -
      a[2] * b[2] -
      a[3] * b[3]
  }
end


local function convertQuaternionToMS3D(q)
  local half =
    math.sqrt(.5)

  local conversion = {
    -half, 0, 0, half
  }

  local inverse = {
    half, 0, 0, half
  }

  return normalizeQuaternion(
    multiplyQuaternion(
      multiplyQuaternion(
        conversion,
        q
      ),

      inverse
    )
  )
end

local function interpolateLinear(
  a,
  b,
  amount
)
  local result = {}

  for index = 1, #a do
    result[index] =
      a[index] +
      (
        b[index] -
        a[index]
      ) * amount
  end

  return result
end


local function slerp(a, b, amount)
  local dot =
    a[1] * b[1] +
    a[2] * b[2] +
    a[3] * b[3] +
    a[4] * b[4]

  local target =
    copyVector(b)

  if dot < 0 then
    dot = -dot

    for index = 1, 4 do
      target[index] =
        -target[index]
    end
  end

  if dot > .9995 then
    return normalizeQuaternion(
      interpolateLinear(
        a,
        target,
        amount
      )
    )
  end

  dot =
    math.max(
      -1,
      math.min(1, dot)
    )

  local angle = math.acos(dot)
  local divisor = math.sin(angle)

  return {
    (
      a[1] *
      math.sin(
        (1 - amount) * angle
      ) +
      target[1] *
      math.sin(amount * angle)
    ) / divisor,

    (
      a[2] *
      math.sin(
        (1 - amount) * angle
      ) +
      target[2] *
      math.sin(amount * angle)
    ) / divisor,

    (
      a[3] *
      math.sin(
        (1 - amount) * angle
      ) +
      target[3] *
      math.sin(amount * angle)
    ) / divisor,

    (
      a[4] *
      math.sin(
        (1 - amount) * angle
      ) +
      target[4] *
      math.sin(amount * angle)
    ) / divisor
  }
end


local function interpolateHermite(
  a,
  outTan,
  b,
  inTan,
  t
)
  local t2 = t * t
  local t3 = t2 * t

  local h1 =
    2 * t3 -
    3 * t2 + 1

  local h2 =
    -2 * t3 +
    3 * t2

  local h3 =
    t3 -
    2 * t2 + t

  local h4 =
    t3 - t2

  local result = {}

  for index = 1, #a do
    result[index] =
      h1 * a[index] +
      h2 * b[index] +
      h3 * outTan[index] +
      h4 * inTan[index]
  end

  return result
end


local function interpolateBezier(
  a,
  outTan,
  b,
  inTan,
  t
)
  local inverse = 1 - t
  local result = {}

  for index = 1, #a do
    result[index] =
      inverse^3 * a[index] +
      3 * inverse^2 *
        t * outTan[index] +
      3 * inverse *
        t^2 * inTan[index] +
      t^3 * b[index]
  end

  return result
end


local function sampleTrack(
  track,
  time,
  sequence,
  default,
  quaternion
)
  if not track then
    return copyVector(default)
  end

  local previous = nil
  local following = nil

  for _, key in ipairs(
    track.keys
  ) do
    if
      key.time >= sequence.start
      and key.time <=
        sequence.finish
    then
      if key.time <= time then
        previous = key
      end

      if key.time >= time then
        following = key
        break
      end
    end
  end

  if not previous and not following then
    return copyVector(default)

  elseif not previous then
    return
      copyVector(
        following.value
      )

  elseif not following then
    return
      copyVector(
        previous.value
      )

  elseif
    previous == following
    or previous.time ==
      following.time
  then
    return
      copyVector(
        previous.value
      )
  end

  local amount =
    (
      time -
      previous.time
    ) /
    (
      following.time -
      previous.time
    )

  local result

  if track.interpolation == 0 then
    result =
      copyVector(
        previous.value
      )

  elseif track.interpolation == 1 then
    if quaternion then
      result =
        slerp(
          previous.value,
          following.value,
          amount
        )
    else
      result =
        interpolateLinear(
          previous.value,
          following.value,
          amount
        )
    end

  elseif track.interpolation == 2 then
    result =
      interpolateHermite(
        previous.value,
        previous.outTan,
        following.value,
        following.inTan,
        amount
      )

  else
    result =
      interpolateBezier(
        previous.value,
        previous.outTan,
        following.value,
        following.inTan,
        amount
      )
  end

  if quaternion then
    return
      normalizeQuaternion(result)
  end

  return result
end


-- Geoset filtering ------------------------------------------------------------

local function filterGeosets(model)
  local filtered = {}

  print('')
  print('=== MDX GEOSET MAP ===')

  for index, geoset in ipairs(
    model.geosets
  ) do
    geoset.originalIndex = index

    local name =
      string.format(
        'geoset_%02d',
        index
      )

    local skipped =
      SKIP_GEOSETS[name] == true

    print(string.format(
      '%s | material=%d | vertices=%d | triangles=%d | %s',
      name,
      geoset.material,
      #geoset.vertices,
      math.floor(
        #geoset.indices / 3
      ),
      skipped
      and 'SKIPPED'
      or 'INCLUDED'
    ))

    if not skipped then
      filtered[
        #filtered + 1
      ] = geoset
    end
  end

  assert(
    #filtered > 0,
    'All geosets were excluded'
  )

  model.geosets = filtered

  print('======================')
  print('')
end


-- Выбирает основной слой материала.
local function chooseMaterialLayer(
  model,
  materialIndex
)
  local material =
    model.materials[
      materialIndex
    ]

  if not material then
    return nil
  end

  local override =
    MATERIAL_LAYER_OVERRIDES[
      materialIndex
    ]

  if override then
    return material.layers[override]
  end

  local bestLayer = nil
  local bestScore = -math.huge

  for _, layer in ipairs(
    material.layers
  ) do
    local texture =
      layer.textureId >= 0
      and model.textures[
        layer.textureId + 1
      ]
      or nil

    local score = 0

    if
      texture
      and texture.path ~= ''
    then
      score = score + 100
    end

    if
      texture
      and texture.replaceableId == 0
    then
      score = score + 20
    end

    if layer.filterMode == 0 then
      score = score + 12

    elseif layer.filterMode == 1 then
      score = score + 10

    elseif layer.filterMode == 2 then
      score = score + 8

    elseif
      layer.filterMode == 3
      or layer.filterMode == 4
    then
      score = score - 10
    end

    if layer.alpha > 0 then
      score = score + 2
    end

    if score > bestScore then
      bestScore = score
      bestLayer = layer
    end
  end

  return bestLayer
end


-- Собирает используемые материалы
-- и назначает им компактные индексы.
local function createOutputMaterials(
  model
)
  local materials = {}
  local indices = {}

  for _, geoset in ipairs(
    model.geosets
  ) do
    local sourceIndex =
      geoset.material + 1

    local outputIndex =
      indices[sourceIndex]

    if outputIndex == nil then
      local layer =
        chooseMaterialLayer(
          model,
          sourceIndex
        )

      local texture = nil

      if
        layer
        and layer.textureId >= 0
      then
        texture =
          model.textures[
            layer.textureId + 1
          ]
      end

      local texturePath =
        convertTexturePath(
          texture,
          layer
          and layer.textureId + 1
          or 0
        )

      local outputMaterial = {
        sourceIndex = sourceIndex,

        name =
          string.format(
            'material_%02d',
            sourceIndex
          ),

        texture = texturePath,

        alpha =
          layer
          and layer.alpha
          or 1,

        filterMode =
          layer
          and layer.filterMode
          or 0,

        coordId =
          layer
          and layer.coordId
          or 0
      }

      materials[
        #materials + 1
      ] = outputMaterial

      outputIndex =
        #materials - 1

      indices[sourceIndex] =
        outputIndex
    end

    geoset.outputMaterial =
      outputIndex

    local material =
      materials[
        outputIndex + 1
      ]

    geoset.outputUvSet =
      (material.coordId or 0) + 1
  end

  assert(
    #materials <= 128,
    'MS3D supports at most 128 materials'
  )

  print('')
  print('=== MDX MATERIAL MAP ===')

  for index, material in ipairs(
    materials
  ) do
    print(string.format(
      'material_%02d -> %s',
      index - 1,
      material.texture
    ))
  end

  print('========================')
  print('')

  return materials
end


-- MS3D helpers ----------------------------------------------------------------

local function safeName(name)
  return
    name:lower():
      gsub('[^%w_%-]', '_')
end


local function writeBinary(
  path,
  data
)
  local file, errorMessage =
    io.open(path, 'wb')

  assert(
    file,
    'Cannot write ' ..
    path ..
    ': ' ..
    tostring(errorMessage)
  )

  file:write(data)
  file:close()
end


local function writeBoneId(
  writer,
  value
)
  writer:u8(
    value < 0
    and value + 256
    or value
  )
end


-- Joint list ------------------------------------------------------------------

local function createJointList(model)
  local order = {}
  local visited = {}
  local visiting = {}

  local function visit(id)
    if visited[id] then
      return
    end

    assert(
      not visiting[id],
      'Bone hierarchy contains a cycle'
    )

    visiting[id] = true

    local node =
      model.nodes[id]

    if
      node.parent ~= 0xffffffff
      and model.nodes[
        node.parent
      ]
    then
      visit(node.parent)
    end

    visiting[id] = nil
    visited[id] = true

    order[
      #order + 1
    ] = id
  end

  for id in pairs(model.nodes) do
    visit(id)
  end

  assert(
    #order <= 128,
    'MS3D supports at most 128 joints'
  )

  local names = {}
  local indices = {}
  local usedNames = {}

  for index, id in ipairs(order) do
    local node =
      model.nodes[id]

    local baseName =
      node.name

    if
      not baseName
      or baseName == ''
    then
      baseName =
        'joint_' .. id
    end

    baseName =
      baseName:
        gsub(
          '[^%w_%-]',
          '_'
        ):
        sub(1, 31)

    local name = baseName
    local suffix = 1

    while
      usedNames[
        name:lower()
      ]
    do
      local ending =
        '_' .. suffix

      name =
        baseName:sub(
          1,
          31 - #ending
        ) ..
        ending

      suffix = suffix + 1
    end

    usedNames[
      name:lower()
    ] = true

    names[id] = name
    indices[id] = index - 1
  end

  return
    order,
    names,
    indices
end


-- Mesh ------------------------------------------------------------------------

local function createMesh(
  model,
  jointIndices
)
  local mesh = {
    vertices = {},
    triangles = {},
    groups = {}
  }

  for geosetIndex, geoset in ipairs(
    model.geosets
  ) do
    local vertexOffset =
      #mesh.vertices

    local uvs =
      geoset.uvs[
        geoset.outputUvSet
        or 1
      ]
      or geoset.uvs[1]
      or {}

    local groupTriangles = {}

    for vertexIndex, position in ipairs(
      geoset.vertices
    ) do
      local groupIndex =
        geoset.vertexGroups[
          vertexIndex
        ] + 1

      local sourceBones =
        geoset.boneGroups[
          groupIndex
        ]
        or {}

      local bones = {}

      for _, boneId in ipairs(
        sourceBones
      ) do
        local jointIndex =
          jointIndices[boneId]

        if
          jointIndex ~= nil
          and #bones < 4
        then
          bones[
            #bones + 1
          ] = jointIndex
        end
      end

      local uv =
        uvs[vertexIndex]
        or {
          0, 0
        }

      local normal =
        geoset.normals[
          vertexIndex
        ]
        or {
          0, 0, 1
        }

      local convertedPosition =
        convertVectorToMS3D(
          position
        )

      local convertedNormal =
        convertVectorToMS3D(
          normal
        )

      mesh.vertices[
        #mesh.vertices + 1
      ] = {
        position = {
          convertedPosition[1] *
            SCALE,

          convertedPosition[2] *
            SCALE,

          convertedPosition[3] *
            SCALE
        },

        normal = {
          convertedNormal[1],
          convertedNormal[2],
          convertedNormal[3]
        },

        uv = {
          uv[1],

          FLIP_V
          and 1 - uv[2]
          or uv[2]
        },

        bones = bones
      }
    end

    local triangleCount =
      math.floor(
        #geoset.indices / 3
      )

    for triangleIndex = 1,
      triangleCount
    do
      local offset =
        (triangleIndex - 1) * 3

      local a =
        geoset.indices[
          offset + 1
        ] + vertexOffset

      local b =
        geoset.indices[
          offset + 2
        ] + vertexOffset

      local c =
        geoset.indices[
          offset + 3
        ] + vertexOffset

      if REVERSE_WINDING then
        b, c = c, b
      end

      local outputTriangle =
        #mesh.triangles

      mesh.triangles[
        #mesh.triangles + 1
      ] = {
        a,
        b,
        c,

        group =
          geosetIndex - 1
      }

      groupTriangles[
        #groupTriangles + 1
      ] = outputTriangle
    end

    mesh.groups[
      #mesh.groups + 1
    ] = {
      name =
        string.format(
          'geoset_%02d',
          geoset.originalIndex
          or geosetIndex
        ),

      triangles =
        groupTriangles,

      material =
        geoset.outputMaterial
        or 0
    }
  end

  assert(
    #mesh.vertices <= 65534,
    'MS3D vertex limit exceeded'
  )

  assert(
    #mesh.triangles <= 65534,
    'MS3D triangle limit exceeded'
  )

  assert(
    #mesh.groups <= 255,
    'MS3D group limit exceeded'
  )

  return mesh
end

-- Animation preparation -------------------------------------------------------

local function quaternionToEuler(q)
  q = normalizeQuaternion(q)

  local x = q[1]
  local y = q[2]
  local z = q[3]
  local w = q[4]

  local rx =
    math.atan2(
      2 * (
        w * x +
        y * z
      ),

      1 -
      2 * (
        x * x +
        y * y
      )
    )

  local sineY =
    2 * (
      w * y -
      z * x
    )

  local ry

  if math.abs(sineY) >= 1 then
    ry =
      sineY >= 0
      and math.pi / 2
      or -math.pi / 2
  else
    ry = math.asin(sineY)
  end

  local rz =
    math.atan2(
      2 * (
        w * z +
        x * y
      ),

      1 -
      2 * (
        y * y +
        z * z
      )
    )

  return {
    rx,
    ry,
    rz
  }
end


local function unwrapEuler(
  current,
  previous
)
  if not previous then
    return current
  end

  for axis = 1, 3 do
    while
      current[axis] -
      previous[axis] >
      math.pi
    do
      current[axis] =
        current[axis] -
        math.pi * 2
    end

    while
      current[axis] -
      previous[axis] <
      -math.pi
    do
      current[axis] =
        current[axis] +
        math.pi * 2
    end
  end

  return current
end


local function createAnimation(
  model,
  joints,
  sequence,
  frameCount
)
  local animation = {}

  for _, id in ipairs(joints) do
    local node =
      model.nodes[id]

    local output = {
      rotation = {},
      translation = {}
    }

    local previousEuler = nil

    for frame = 1, frameCount do
      local amount =
        frameCount == 1
        and 0
        or (
          frame - 1
        ) /
        (
          frameCount - 1
        )

      local time =
        sequence.start +
        (
          sequence.finish -
          sequence.start
        ) * amount

      local rotation =
        sampleTrack(
          node.tracks.rotation,
          time,
          sequence,
          {
            0, 0, 0, 1
          },
          true
        )

      local translation =
        sampleTrack(
          node.tracks.translation,
          time,
          sequence,
          {
            0, 0, 0
          },
          false
        )

      rotation =
        convertQuaternionToMS3D(
          rotation
        )

      translation =
        convertVectorToMS3D(
          translation
        )

      local euler =
        unwrapEuler(
          quaternionToEuler(
            rotation
          ),
          previousEuler
        )

      previousEuler = {
        euler[1],
        euler[2],
        euler[3]
      }

      output.rotation[frame] =
        euler

      output.translation[frame] = {
        translation[1] * SCALE,
        translation[2] * SCALE,
        translation[3] * SCALE
      }
    end

    animation[id] = output
  end

  return animation
end


-- MS3D writer -----------------------------------------------------------------

local function writeMaterial(
  writer,
  material
)
  writer:fixedString(
    material.name,
    32
  )

  -- Ambient.
  writer:f32(.2)
  writer:f32(.2)
  writer:f32(.2)
  writer:f32(1)

  -- Diffuse.
  writer:f32(1)
  writer:f32(1)
  writer:f32(1)
  writer:f32(1)

  -- Specular.
  writer:f32(0)
  writer:f32(0)
  writer:f32(0)
  writer:f32(1)

  -- Emissive.
  writer:f32(0)
  writer:f32(0)
  writer:f32(0)
  writer:f32(1)

  -- Shininess.
  writer:f32(0)

  -- Transparency.
  writer:f32(
    material.alpha or 1
  )

  -- Mode.
  writer:u8(0)

  writer:fixedString(
    material.texture
      or DEFAULT_TEXTURE,
    128
  )

  writer:fixedString('', 128)
end


local function createMS3D(
  model,
  sequence,
  materials
)
  local joints,
    jointNames,
    jointIndices =
    createJointList(model)

  local mesh =
    createMesh(
      model,
      jointIndices
    )

  local duration =
    sequence.finish -
    sequence.start

  local frameCount =
    math.floor(
      duration *
      FPS /
      1000 +
      .5
    ) + 1

  assert(
    frameCount <= 65535,
    'Too many animation frames'
  )

  local animation =
    createAnimation(
      model,
      joints,
      sequence,
      frameCount
    )

  local writer = Writer.new()

  writer:bytes('MS3D000000')
  writer:u32(4)

  -- Vertices.
  writer:u16(
    #mesh.vertices
  )

  for _, vertex in ipairs(
    mesh.vertices
  ) do
    writer:u8(0)

    writer:f32(
      vertex.position[1]
    )

    writer:f32(
      vertex.position[2]
    )

    writer:f32(
      vertex.position[3]
    )

    writeBoneId(
      writer,
      vertex.bones[1] or -1
    )

    writer:u8(0)
  end

  -- Triangles.
  writer:u16(
    #mesh.triangles
  )

  for _, triangle in ipairs(
    mesh.triangles
  ) do
    writer:u16(0)

    writer:u16(triangle[1])
    writer:u16(triangle[2])
    writer:u16(triangle[3])

    for corner = 1, 3 do
      local vertex =
        mesh.vertices[
          triangle[corner] + 1
        ]

      writer:f32(
        vertex.normal[1]
      )

      writer:f32(
        vertex.normal[2]
      )

      writer:f32(
        vertex.normal[3]
      )
    end

    for corner = 1, 3 do
      writer:f32(
        mesh.vertices[
          triangle[corner] + 1
        ].uv[1]
      )
    end

    for corner = 1, 3 do
      writer:f32(
        mesh.vertices[
          triangle[corner] + 1
        ].uv[2]
      )
    end

    writer:u8(1)
    writer:u8(triangle.group)
  end

  -- Groups.
  writer:u16(
    #mesh.groups
  )

  for _, group in ipairs(
    mesh.groups
  ) do
    writer:u8(0)

    writer:fixedString(
      group.name,
      32
    )

    writer:u16(
      #group.triangles
    )

    for _, triangleIndex in ipairs(
      group.triangles
    ) do
      writer:u16(
        triangleIndex
      )
    end

    -- Индекс материала MS3D.
    writer:u8(
      group.material
    )
  end

  -- Materials.
  writer:u16(
    #materials
  )

  for _, material in ipairs(
    materials
  ) do
    writeMaterial(
      writer,
      material
    )
  end

  -- Animation information.
  writer:f32(FPS)
  writer:f32(0)
  writer:u32(frameCount)

  -- Joints.
  writer:u16(#joints)

  for _, id in ipairs(joints) do
    local node =
      model.nodes[id]

    local pivot =
      model.pivots[id]
      or {
        0, 0, 0
      }

    local parentPivot = {
      0, 0, 0
    }

    local parentName = ''

    if
      node.parent ~= 0xffffffff
      and model.nodes[
        node.parent
      ]
    then
      parentPivot =
        model.pivots[
          node.parent
        ]
        or parentPivot

      parentName =
        jointNames[
          node.parent
        ]
    end

    writer:u8(0)

    writer:fixedString(
      jointNames[id],
      32
    )

    writer:fixedString(
      parentName,
      32
    )

    -- Базовое вращение.
    writer:f32(0)
    writer:f32(0)
    writer:f32(0)

    local relativePivot =
      convertVectorToMS3D({
        pivot[1] -
          parentPivot[1],

        pivot[2] -
          parentPivot[2],

        pivot[3] -
          parentPivot[3]
      })

    writer:f32(
      relativePivot[1] *
      SCALE
    )

    writer:f32(
      relativePivot[2] *
      SCALE
    )

    writer:f32(
      relativePivot[3] *
      SCALE
    )

    writer:u16(frameCount)
    writer:u16(frameCount)

    local keys =
      animation[id]

    for frame = 1, frameCount do
      local rotation =
        keys.rotation[frame]

      writer:f32(
        (frame - 1) /
        FPS
      )

      writer:f32(rotation[1])
      writer:f32(rotation[2])
      writer:f32(rotation[3])
    end

    for frame = 1, frameCount do
      local translation =
        keys.translation[frame]

      writer:f32(
        (frame - 1) /
        FPS
      )

      writer:f32(
        translation[1]
      )

      writer:f32(
        translation[2]
      )

      writer:f32(
        translation[3]
      )
    end
  end

  -- Empty comments extension.
  writer:u32(1)
  writer:u32(0)
  writer:u32(0)
  writer:u32(0)
  writer:u32(0)

  -- Extended vertex weights,
  -- version 2.
  writer:u32(2)

  for _, vertex in ipairs(
    mesh.vertices
  ) do
    local bones =
      vertex.bones

    local count = #bones

    writeBoneId(
      writer,
      bones[2] or -1
    )

    writeBoneId(
      writer,
      bones[3] or -1
    )

    writeBoneId(
      writer,
      bones[4] or -1
    )

    if count == 1 then
      writer:u8(100)
      writer:u8(0)
      writer:u8(0)

    elseif count == 2 then
      writer:u8(50)
      writer:u8(50)
      writer:u8(0)

    elseif count == 3 then
      writer:u8(33)
      writer:u8(33)
      writer:u8(34)

    elseif count >= 4 then
      writer:u8(25)
      writer:u8(25)
      writer:u8(25)

    else
      writer:u8(0)
      writer:u8(0)
      writer:u8(0)
    end

    writer:u32(0)
  end

  return
    writer:result(),
    frameCount,
    #joints
end


-- LÖVR entry point ------------------------------------------------------------

function lovr.load()
  local source, errorMessage =
    lovr.filesystem.read(INPUT)

  assert(
    source,
    'Cannot read ' ..
    INPUT ..
    ': ' ..
    tostring(errorMessage)
  )

  local model =
    parseMDX(source)

  filterGeosets(model)

  local materials =
    createOutputMaterials(model)

  for _, node in pairs(
    model.nodes
  ) do
    if node.tracks.scale then
      print(
        'Warning: animated scale is not supported by MS3D: ' ..
        tostring(node.name)
      )
    end
  end

  local exported = 0

  -- Экспортирует все найденные
  -- в MDX последовательности.
  for _, sequence in ipairs(
    model.sequences
  ) do
    print(
      'Exporting: ' ..
      sequence.name
    )

    local output,
      frameCount,
      jointCount =
      createMS3D(
        model,
        sequence,
        materials
      )

    local filename =
      'MODEL_' ..
      safeName(
        sequence.name
      ) ..
      '.ms3d'

    local path =
      OUTPUT_DIR ..
      '\\' ..
      filename

    writeBinary(
      path,
      output
    )

    print(string.format(
      'Created %s: frames=%d, joints=%d, materials=%d',
      path,
      frameCount,
      jointCount,
      #materials
    ))

    exported =
      exported + 1

    output = nil
    collectgarbage('collect')
  end

  source = nil
  model = nil
  materials = nil

  collectgarbage('collect')

  print(
    'MS3D export complete: ' ..
    tostring(exported) ..
    ' animations'
  )

  if lovr.event then
    lovr.event.quit()
  end
end