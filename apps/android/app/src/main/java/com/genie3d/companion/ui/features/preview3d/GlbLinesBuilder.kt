package com.genie3d.companion.ui.features.preview3d

import org.json.JSONArray
import org.json.JSONObject
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin

/**
 * Builds valid minimal glTF 2.0 binary (GLB) payloads in memory for Filament `gltfio`
 * `AssetLoader` + `ResourceLoader` using `LINES` (`mode = 1`) and `KHR_materials_unlit`.
 */
internal object GlbLinesBuilder {
    private const val GLTF_MAGIC = 0x46546C67 // "glTF"
    private const val GLTF_VERSION = 2
    private const val CHUNK_JSON = 0x4E4F534A // "JSON"
    private const val CHUNK_BIN = 0x004E4942  // "BIN\0"

    private const val COMPONENT_TYPE_UNSIGNED_BYTE = 5121
    private const val COMPONENT_TYPE_UNSIGNED_SHORT = 5123
    private const val COMPONENT_TYPE_UNSIGNED_INT = 5125
    private const val COMPONENT_TYPE_FLOAT = 5126

    private const val MODE_LINES = 1
    private const val MODE_TRIANGLES = 4
    private const val MODE_TRIANGLE_STRIP = 5
    private const val MODE_TRIANGLE_FAN = 6

    private const val MAX_WIREFRAME_EDGES = 65_000

    fun hexToLinearRgb(hex: Int): FloatArray {
        val r = ((hex ushr 16) and 0xFF) / 255.0f
        val g = ((hex ushr 8) and 0xFF) / 255.0f
        val b = (hex and 0xFF) / 255.0f
        return floatArrayOf(srgbToLinear(r), srgbToLinear(g), srgbToLinear(b))
    }

    fun parseHexColorToLinearRgb(hexString: String?): FloatArray? {
        if (hexString == null || hexString.length != 7 || hexString[0] != '#') return null
        val value = hexString.substring(1).toIntOrNull(16) ?: return null
        return hexToLinearRgb(value)
    }

    private fun srgbToLinear(c: Float): Float {
        return if (c <= 0.04045f) c / 12.92f else Math.pow(((c + 0.055) / 1.055), 2.4).toFloat()
    }

    /**
     * Generates an in-memory `LINES` GLB floor grid at `y = yOffset`:
     * - Primitive 0: `#1E293B` cell lines
     * - Primitive 1: `#3B82F6` center axis lines
     */
    fun buildFloorGridGlb(
        halfExtent: Float = 1.5f,
        step: Float = 0.25f,
        yOffset: Float = -0.5f,
        cellColorHex: Int = 0x1E293B,
        centerColorHex: Int = 0x3B82F6,
    ): ByteBuffer {
        val cellVerts = ArrayList<Float>()
        val centerVerts = ArrayList<Float>()

        val steps = kotlin.math.round(halfExtent / step).toInt().coerceAtLeast(1)
        for (i in -steps..steps) {
            val coord = i * step
            if (i == 0) {
                val centerY = yOffset + 0.002f
                // X axis (along X at z = 0)
                centerVerts.add(-halfExtent); centerVerts.add(centerY); centerVerts.add(0f)
                centerVerts.add(halfExtent); centerVerts.add(centerY); centerVerts.add(0f)
                // Z axis (along Z at x = 0)
                centerVerts.add(0f); centerVerts.add(centerY); centerVerts.add(-halfExtent)
                centerVerts.add(0f); centerVerts.add(centerY); centerVerts.add(halfExtent)
            } else {
                // Parallel to X at z = coord
                cellVerts.add(-halfExtent); cellVerts.add(yOffset); cellVerts.add(coord)
                cellVerts.add(halfExtent); cellVerts.add(yOffset); cellVerts.add(coord)
                // Parallel to Z at x = coord
                cellVerts.add(coord); cellVerts.add(yOffset); cellVerts.add(-halfExtent)
                cellVerts.add(coord); cellVerts.add(yOffset); cellVerts.add(halfExtent)
            }
        }

        val cellPosBytes = cellVerts.size * 4
        val centerPosBytes = centerVerts.size * 4
        val totalBinBytes = cellPosBytes + centerPosBytes

        val binBuf = ByteBuffer.allocate(totalBinBytes).order(ByteOrder.LITTLE_ENDIAN)
        for (v in cellVerts) binBuf.putFloat(v)
        for (v in centerVerts) binBuf.putFloat(v)
        val binArray = binBuf.array()

        val (cellMin, cellMax) = computeMinMax(cellVerts)
        val (centerMin, centerMax) = computeMinMax(centerVerts)

        val cellRgb = hexToLinearRgb(cellColorHex)
        val centerRgb = hexToLinearRgb(centerColorHex)

        val root = JSONObject()
            .put("asset", JSONObject().put("version", "2.0").put("generator", "Genie3D-Android"))
            .put("extensionsUsed", JSONArray().put("KHR_materials_unlit"))
            .put("scene", 0)
            .put("scenes", JSONArray().put(JSONObject().put("nodes", JSONArray().put(0))))
            .put("nodes", JSONArray().put(JSONObject().put("mesh", 0)))
            .put(
                "meshes",
                JSONArray().put(
                    JSONObject().put(
                        "primitives",
                        JSONArray()
                            .put(
                                JSONObject()
                                    .put("attributes", JSONObject().put("POSITION", 0))
                                    .put("mode", MODE_LINES)
                                    .put("material", 0)
                            )
                            .put(
                                JSONObject()
                                    .put("attributes", JSONObject().put("POSITION", 1))
                                    .put("mode", MODE_LINES)
                                    .put("material", 1)
                            )
                    )
                )
            )
            .put(
                "materials",
                JSONArray()
                    .put(unlitMaterialJson("grid_cell", cellRgb))
                    .put(unlitMaterialJson("grid_center", centerRgb))
            )
            .put(
                "buffers",
                JSONArray().put(JSONObject().put("byteLength", totalBinBytes))
            )
            .put(
                "bufferViews",
                JSONArray()
                    .put(
                        JSONObject()
                            .put("buffer", 0)
                            .put("byteOffset", 0)
                            .put("byteLength", cellPosBytes)
                            .put("target", 34962)
                    )
                    .put(
                        JSONObject()
                            .put("buffer", 0)
                            .put("byteOffset", cellPosBytes)
                            .put("byteLength", centerPosBytes)
                            .put("target", 34962)
                    )
            )
            .put(
                "accessors",
                JSONArray()
                    .put(vec3FloatAccessorJson(0, cellVerts.size / 3, cellMin, cellMax))
                    .put(vec3FloatAccessorJson(1, centerVerts.size / 3, centerMin, centerMax))
            )

        return packGlb(root.toString(), binArray)
    }

    /**
     * Extracts triangle edges from a source GLB into a `LINES` (`mode = 1`) GLB overlay.
     * Falls back to a bounding-box wireframe cage if the source GLB uses compressed geometry.
     */
    fun buildWireframeGlb(
        sourceGlbBytes: ByteArray,
        colorHex: Int = 0x60A5FA,
        fallbackMin: FloatArray? = null,
        fallbackMax: FloatArray? = null,
    ): ByteBuffer? {
        val extracted = runCatching { extractWorldLineVertices(sourceGlbBytes) }.getOrNull()
        val linePositions = if (extracted != null && extracted.size >= 6) {
            extracted
        } else if (fallbackMin != null && fallbackMax != null && fallbackMin.size >= 3 && fallbackMax.size >= 3) {
            buildBoundingBoxLines(fallbackMin, fallbackMax)
        } else {
            return null
        }

        val posByteLength = linePositions.size * 4
        val binBuf = ByteBuffer.allocate(posByteLength).order(ByteOrder.LITTLE_ENDIAN)
        for (f in linePositions) binBuf.putFloat(f)

        val (minArr, maxArr) = computeMinMax(linePositions)
        val rgb = hexToLinearRgb(colorHex)

        val root = JSONObject()
            .put("asset", JSONObject().put("version", "2.0").put("generator", "Genie3D-Android"))
            .put("extensionsUsed", JSONArray().put("KHR_materials_unlit"))
            .put("scene", 0)
            .put("scenes", JSONArray().put(JSONObject().put("nodes", JSONArray().put(0))))
            .put("nodes", JSONArray().put(JSONObject().put("mesh", 0)))
            .put(
                "meshes",
                JSONArray().put(
                    JSONObject().put(
                        "primitives",
                        JSONArray().put(
                            JSONObject()
                                .put("attributes", JSONObject().put("POSITION", 0))
                                .put("mode", MODE_LINES)
                                .put("material", 0)
                        )
                    )
                )
            )
            .put("materials", JSONArray().put(unlitMaterialJson("wireframe", rgb)))
            .put("buffers", JSONArray().put(JSONObject().put("byteLength", posByteLength)))
            .put(
                "bufferViews",
                JSONArray().put(
                    JSONObject()
                        .put("buffer", 0)
                        .put("byteOffset", 0)
                        .put("byteLength", posByteLength)
                        .put("target", 34962)
                )
            )
            .put(
                "accessors",
                JSONArray().put(vec3FloatAccessorJson(0, linePositions.size / 3, minArr, maxArr))
            )

        return packGlb(root.toString(), binBuf.array())
    }

    private fun extractWorldLineVertices(glbBytes: ByteArray): FloatArray? {
        if (glbBytes.size < 20) return null
        val buf = ByteBuffer.wrap(glbBytes).order(ByteOrder.LITTLE_ENDIAN)
        val magic = buf.getInt(0)
        val version = buf.getInt(4)
        if (magic != GLTF_MAGIC || version != GLTF_VERSION) return null

        var jsonText: String? = null
        var binOffset = -1
        var binLength = 0
        var offset = 12
        while (offset.toLong() + 8L <= glbBytes.size.toLong()) {
            val chunkLen = buf.getInt(offset)
            val chunkType = buf.getInt(offset + 4)
            val dataStart = offset + 8
            if (chunkLen < 0 || dataStart.toLong() + chunkLen.toLong() > glbBytes.size.toLong()) break
            when (chunkType) {
                CHUNK_JSON -> jsonText = String(glbBytes, dataStart, chunkLen, Charsets.UTF_8)
                CHUNK_BIN -> {
                    binOffset = dataStart
                    binLength = chunkLen
                }
            }
            offset = (dataStart.toLong() + chunkLen.toLong()).toInt()
        }
        if (jsonText == null || binOffset < 0) return null

        val gltf = JSONObject(jsonText)
        val meshes = gltf.optJSONArray("meshes") ?: return null
        val accessors = gltf.optJSONArray("accessors") ?: return null
        val bufferViews = gltf.optJSONArray("bufferViews") ?: return null
        val nodes = gltf.optJSONArray("nodes")

        val nodeTransforms = ArrayList<Pair<Int, FloatArray>>()
        if (nodes != null) {
            val scenes = gltf.optJSONArray("scenes")
            val sceneIdx = gltf.optInt("scene", 0)
            val rootNodes = scenes?.optJSONObject(sceneIdx)?.optJSONArray("nodes")
            if (rootNodes != null) {
                for (i in 0 until rootNodes.length()) {
                    collectNodeMeshes(
                        nodes = nodes,
                        nodeIndex = rootNodes.getInt(i),
                        parentMatrix = identityMat4(),
                        out = nodeTransforms,
                    )
                }
            } else {
                for (i in 0 until nodes.length()) {
                    val node = nodes.optJSONObject(i) ?: continue
                    if (node.has("mesh")) {
                        nodeTransforms.add(node.getInt("mesh") to nodeLocalMatrix(node))
                    }
                }
            }
        } else {
            for (i in 0 until meshes.length()) {
                nodeTransforms.add(i to identityMat4())
            }
        }

        val outFloats = ArrayList<Float>()
        var edgeCount = 0

        for ((meshIndex, worldMat) in nodeTransforms) {
            if (edgeCount >= MAX_WIREFRAME_EDGES) break
            val mesh = meshes.optJSONObject(meshIndex) ?: continue
            val primitives = mesh.optJSONArray("primitives") ?: continue
            for (p in 0 until primitives.length()) {
                if (edgeCount >= MAX_WIREFRAME_EDGES) break
                val prim = primitives.optJSONObject(p) ?: continue
                val mode = prim.optInt("mode", MODE_TRIANGLES)
                if (mode != MODE_TRIANGLES && mode != MODE_TRIANGLE_STRIP && mode != MODE_TRIANGLE_FAN) continue

                val attrs = prim.optJSONObject("attributes") ?: continue
                val posAccIdx = attrs.optInt("POSITION", -1)
                if (posAccIdx < 0 || posAccIdx >= accessors.length()) continue
                val posAcc = accessors.getJSONObject(posAccIdx)
                if (posAcc.optInt("componentType") != COMPONENT_TYPE_FLOAT || posAcc.optString("type") != "VEC3") continue

                val posBvIdx = posAcc.optInt("bufferView", -1)
                if (posBvIdx < 0 || posBvIdx >= bufferViews.length()) continue
                val posBv = bufferViews.getJSONObject(posBvIdx)
                if (posBv.optInt("buffer", 0) != 0) continue

                val vertexCount = posAcc.optInt("count", 0)
                if (vertexCount <= 0) continue
                val posBvOffset = posBv.optInt("byteOffset", 0)
                val posAccOffset = posAcc.optInt("byteOffset", 0)
                if (posBvOffset < 0 || posAccOffset < 0) continue
                val posBaseLong = binOffset.toLong() + posBvOffset.toLong() + posAccOffset.toLong()
                val posStrideLong = max(12, posBv.optInt("byteStride", 12)).toLong()
                val binEndLong = binOffset.toLong() + binLength.toLong()
                if (posBaseLong + (vertexCount.toLong() - 1L) * posStrideLong + 12L > binEndLong) continue
                if (vertexCount.toLong() * 3L > Int.MAX_VALUE.toLong()) continue

                val transformed = FloatArray(vertexCount * 3)
                for (v in 0 until vertexCount) {
                    val vOff = (posBaseLong + v.toLong() * posStrideLong).toInt()
                    val lx = buf.getFloat(vOff)
                    val ly = buf.getFloat(vOff + 4)
                    val lz = buf.getFloat(vOff + 8)
                    transformed[v * 3] = worldMat[0] * lx + worldMat[4] * ly + worldMat[8] * lz + worldMat[12]
                    transformed[v * 3 + 1] = worldMat[1] * lx + worldMat[5] * ly + worldMat[9] * lz + worldMat[13]
                    transformed[v * 3 + 2] = worldMat[2] * lx + worldMat[6] * ly + worldMat[10] * lz + worldMat[14]
                }

                val indices = readIndices(prim, accessors, bufferViews, buf, binOffset, binLength, vertexCount)
                    ?: continue

                val seenEdges = HashSet<Long>()
                val emitEdge = { a: Int, b: Int ->
                    if (edgeCount < MAX_WIREFRAME_EDGES && a in 0 until vertexCount && b in 0 until vertexCount && a != b) {
                        val lo = min(a, b)
                        val hi = max(a, b)
                        val key = (lo.toLong() shl 32) or (hi.toLong() and 0xFFFFFFFFL)
                        if (seenEdges.add(key)) {
                            outFloats.add(transformed[a * 3])
                            outFloats.add(transformed[a * 3 + 1])
                            outFloats.add(transformed[a * 3 + 2])
                            outFloats.add(transformed[b * 3])
                            outFloats.add(transformed[b * 3 + 1])
                            outFloats.add(transformed[b * 3 + 2])
                            edgeCount++
                        }
                    }
                }

                when (mode) {
                    MODE_TRIANGLES -> {
                        var i = 0
                        while (i + 2 < indices.size && edgeCount < MAX_WIREFRAME_EDGES) {
                            val i0 = indices[i]
                            val i1 = indices[i + 1]
                            val i2 = indices[i + 2]
                            emitEdge(i0, i1)
                            emitEdge(i1, i2)
                            emitEdge(i2, i0)
                            i += 3
                        }
                    }
                    MODE_TRIANGLE_STRIP -> {
                        for (i in 0 until indices.size - 2) {
                            if (edgeCount >= MAX_WIREFRAME_EDGES) break
                            val i0 = indices[i]
                            val i1 = indices[i + 1]
                            val i2 = indices[i + 2]
                            emitEdge(i0, i1)
                            emitEdge(i1, i2)
                            emitEdge(i2, i0)
                        }
                    }
                    MODE_TRIANGLE_FAN -> {
                        if (indices.size >= 3) {
                            val root = indices[0]
                            for (i in 1 until indices.size - 1) {
                                if (edgeCount >= MAX_WIREFRAME_EDGES) break
                                emitEdge(root, indices[i])
                                emitEdge(indices[i], indices[i + 1])
                                emitEdge(indices[i + 1], root)
                            }
                        }
                    }
                }
            }
        }
        return if (outFloats.isEmpty()) null else outFloats.toFloatArray()
    }

    private fun readIndices(
        prim: JSONObject,
        accessors: JSONArray,
        bufferViews: JSONArray,
        buf: ByteBuffer,
        binOffset: Int,
        binLength: Int,
        vertexCount: Int,
    ): IntArray? {
        val idxAccIdx = prim.optInt("indices", -1)
        if (idxAccIdx < 0) {
            return IntArray(vertexCount) { it }
        }
        if (idxAccIdx >= accessors.length()) return null
        val acc = accessors.getJSONObject(idxAccIdx)
        val bvIdx = acc.optInt("bufferView", -1)
        if (bvIdx < 0 || bvIdx >= bufferViews.length()) return null
        val bv = bufferViews.getJSONObject(bvIdx)
        if (bv.optInt("buffer", 0) != 0) return null

        val count = acc.optInt("count", 0)
        if (count <= 0) return null
        val compType = acc.optInt("componentType")
        val elemSize = when (compType) {
            COMPONENT_TYPE_UNSIGNED_BYTE -> 1
            COMPONENT_TYPE_UNSIGNED_SHORT -> 2
            COMPONENT_TYPE_UNSIGNED_INT -> 4
            else -> return null
        }
        val bvOffset = bv.optInt("byteOffset", 0)
        val accOffset = acc.optInt("byteOffset", 0)
        if (bvOffset < 0 || accOffset < 0) return null
        val strideLong = max(elemSize, bv.optInt("byteStride", elemSize)).toLong()
        val baseLong = binOffset.toLong() + bvOffset.toLong() + accOffset.toLong()
        val binEndLong = binOffset.toLong() + binLength.toLong()
        if (baseLong + (count.toLong() - 1L) * strideLong + elemSize.toLong() > binEndLong) return null

        val result = IntArray(count)
        for (i in 0 until count) {
            val pos = (baseLong + i.toLong() * strideLong).toInt()
            result[i] = when (compType) {
                COMPONENT_TYPE_UNSIGNED_BYTE -> buf.get(pos).toInt() and 0xFF
                COMPONENT_TYPE_UNSIGNED_SHORT -> buf.getShort(pos).toInt() and 0xFFFF
                COMPONENT_TYPE_UNSIGNED_INT -> buf.getInt(pos)
                else -> 0
            }
        }
        return result
    }

    private fun collectNodeMeshes(
        nodes: JSONArray,
        nodeIndex: Int,
        parentMatrix: FloatArray,
        out: MutableList<Pair<Int, FloatArray>>,
    ) {
        if (nodeIndex < 0 || nodeIndex >= nodes.length()) return
        val node = nodes.optJSONObject(nodeIndex) ?: return
        val world = mulMat4(parentMatrix, nodeLocalMatrix(node))
        if (node.has("mesh")) {
            out.add(node.getInt("mesh") to world)
        }
        val children = node.optJSONArray("children") ?: return
        for (i in 0 until children.length()) {
            collectNodeMeshes(nodes, children.getInt(i), world, out)
        }
    }

    private fun nodeLocalMatrix(node: JSONObject): FloatArray {
        val matArr = node.optJSONArray("matrix")
        if (matArr != null && matArr.length() == 16) {
            return FloatArray(16) { matArr.optDouble(it, if (it % 5 == 0) 1.0 else 0.0).toFloat() }
        }
        val tArr = node.optJSONArray("translation")
        val tx = tArr?.optDouble(0, 0.0)?.toFloat() ?: 0f
        val ty = tArr?.optDouble(1, 0.0)?.toFloat() ?: 0f
        val tz = tArr?.optDouble(2, 0.0)?.toFloat() ?: 0f

        val rArr = node.optJSONArray("rotation")
        val qx = rArr?.optDouble(0, 0.0)?.toFloat() ?: 0f
        val qy = rArr?.optDouble(1, 0.0)?.toFloat() ?: 0f
        val qz = rArr?.optDouble(2, 0.0)?.toFloat() ?: 0f
        val qw = rArr?.optDouble(3, 1.0)?.toFloat() ?: 1f

        val sArr = node.optJSONArray("scale")
        val sx = sArr?.optDouble(0, 1.0)?.toFloat() ?: 1f
        val sy = sArr?.optDouble(1, 1.0)?.toFloat() ?: 1f
        val sz = sArr?.optDouble(2, 1.0)?.toFloat() ?: 1f

        val x2 = qx + qx
        val y2 = qy + qy
        val z2 = qz + qz
        val xx = qx * x2
        val xy = qx * y2
        val xz = qx * z2
        val yy = qy * y2
        val yz = qy * z2
        val zz = qz * z2
        val wx = qw * x2
        val wy = qw * y2
        val wz = qw * z2

        return floatArrayOf(
            (1f - (yy + zz)) * sx, (xy + wz) * sx, (xz - wy) * sx, 0f,
            (xy - wz) * sy, (1f - (xx + zz)) * sy, (yz + wx) * sy, 0f,
            (xz + wy) * sz, (yz - wx) * sz, (1f - (xx + yy)) * sz, 0f,
            tx, ty, tz, 1f,
        )
    }

    private fun identityMat4(): FloatArray = floatArrayOf(
        1f, 0f, 0f, 0f,
        0f, 1f, 0f, 0f,
        0f, 0f, 1f, 0f,
        0f, 0f, 0f, 1f,
    )

    private fun mulMat4(a: FloatArray, b: FloatArray): FloatArray {
        val out = FloatArray(16)
        for (col in 0..3) {
            for (row in 0..3) {
                out[col * 4 + row] =
                    a[row] * b[col * 4] +
                    a[4 + row] * b[col * 4 + 1] +
                    a[8 + row] * b[col * 4 + 2] +
                    a[12 + row] * b[col * 4 + 3]
            }
        }
        return out
    }

    private fun buildBoundingBoxLines(minV: FloatArray, maxV: FloatArray): FloatArray {
        val x0 = minV[0]; val y0 = minV[1]; val z0 = minV[2]
        val x1 = maxV[0]; val y1 = maxV[1]; val z1 = maxV[2]
        return floatArrayOf(
            x0, y0, z0, x1, y0, z0,
            x1, y0, z0, x1, y0, z1,
            x1, y0, z1, x0, y0, z1,
            x0, y0, z1, x0, y0, z0,
            x0, y1, z0, x1, y1, z0,
            x1, y1, z0, x1, y1, z1,
            x1, y1, z1, x0, y1, z1,
            x0, y1, z1, x0, y1, z0,
            x0, y0, z0, x0, y1, z0,
            x1, y0, z0, x1, y1, z0,
            x1, y0, z1, x1, y1, z1,
            x0, y0, z1, x0, y1, z1,
        )
    }

    private fun unlitMaterialJson(name: String, linearRgb: FloatArray): JSONObject =
        JSONObject()
            .put("name", name)
            .put(
                "pbrMetallicRoughness",
                JSONObject()
                    .put(
                        "baseColorFactor",
                        JSONArray()
                            .put(linearRgb[0].toDouble())
                            .put(linearRgb[1].toDouble())
                            .put(linearRgb[2].toDouble())
                            .put(1.0)
                    )
                    .put("metallicFactor", 0.0)
                    .put("roughnessFactor", 1.0)
            )
            .put(
                "emissiveFactor",
                JSONArray()
                    .put(linearRgb[0].toDouble())
                    .put(linearRgb[1].toDouble())
                    .put(linearRgb[2].toDouble())
            )
            .put("extensions", JSONObject().put("KHR_materials_unlit", JSONObject()))

    private fun vec3FloatAccessorJson(
        bufferViewIndex: Int,
        count: Int,
        minArr: FloatArray,
        maxArr: FloatArray,
    ): JSONObject =
        JSONObject()
            .put("bufferView", bufferViewIndex)
            .put("componentType", COMPONENT_TYPE_FLOAT)
            .put("count", count)
            .put("type", "VEC3")
            .put(
                "min",
                JSONArray()
                    .put(minArr[0].toDouble())
                    .put(minArr[1].toDouble())
                    .put(minArr[2].toDouble())
            )
            .put(
                "max",
                JSONArray()
                    .put(maxArr[0].toDouble())
                    .put(maxArr[1].toDouble())
                    .put(maxArr[2].toDouble())
            )

    private fun computeMinMax(verts: List<Float>): Pair<FloatArray, FloatArray> {
        if (verts.size < 3) return floatArrayOf(0f, 0f, 0f) to floatArrayOf(0f, 0f, 0f)
        val minArr = floatArrayOf(verts[0], verts[1], verts[2])
        val maxArr = floatArrayOf(verts[0], verts[1], verts[2])
        var i = 0
        while (i + 2 < verts.size) {
            minArr[0] = min(minArr[0], verts[i])
            minArr[1] = min(minArr[1], verts[i + 1])
            minArr[2] = min(minArr[2], verts[i + 2])
            maxArr[0] = max(maxArr[0], verts[i])
            maxArr[1] = max(maxArr[1], verts[i + 1])
            maxArr[2] = max(maxArr[2], verts[i + 2])
            i += 3
        }
        return minArr to maxArr
    }

    private fun computeMinMax(verts: FloatArray): Pair<FloatArray, FloatArray> {
        if (verts.size < 3) return floatArrayOf(0f, 0f, 0f) to floatArrayOf(0f, 0f, 0f)
        val minArr = floatArrayOf(verts[0], verts[1], verts[2])
        val maxArr = floatArrayOf(verts[0], verts[1], verts[2])
        var i = 0
        while (i + 2 < verts.size) {
            minArr[0] = min(minArr[0], verts[i])
            minArr[1] = min(minArr[1], verts[i + 1])
            minArr[2] = min(minArr[2], verts[i + 2])
            maxArr[0] = max(maxArr[0], verts[i])
            maxArr[1] = max(maxArr[1], verts[i + 1])
            maxArr[2] = max(maxArr[2], verts[i + 2])
            i += 3
        }
        return minArr to maxArr
    }

    private fun packGlb(jsonString: String, binBytes: ByteArray): ByteBuffer {
        val rawJson = jsonString.toByteArray(Charsets.UTF_8)
        val jsonPad = (4 - (rawJson.size % 4)) % 4
        val jsonChunkLen = rawJson.size + jsonPad

        val binPad = (4 - (binBytes.size % 4)) % 4
        val binChunkLen = binBytes.size + binPad

        val totalLength = 12 + 8 + jsonChunkLen + 8 + binChunkLen
        val out = ByteBuffer.allocateDirect(totalLength).order(ByteOrder.LITTLE_ENDIAN)

        // GLB Header
        out.putInt(GLTF_MAGIC)
        out.putInt(GLTF_VERSION)
        out.putInt(totalLength)

        // JSON Chunk
        out.putInt(jsonChunkLen)
        out.putInt(CHUNK_JSON)
        out.put(rawJson)
        repeat(jsonPad) { out.put(0x20.toByte()) }

        // BIN Chunk
        out.putInt(binChunkLen)
        out.putInt(CHUNK_BIN)
        out.put(binBytes)
        repeat(binPad) { out.put(0x00.toByte()) }

        out.rewind()
        return out
    }
}
