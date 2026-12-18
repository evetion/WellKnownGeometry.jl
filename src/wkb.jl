"""
Well Known Binary (WKB) represents `geometry` as:
- `UInt8` an endianness header
- `UInt32` a geometry type (if not known beforehand)
- `UInt32` the number of subgeometries (if any depending on the type)
- `Vector{geometry}` the subgeometries (if any depending on the type) or
- `Vector{Float64}` the coordinates of the underlying points

Knowing the type of subgeometries (and thus the Simple Features type hierarchy) is required.
For example, because a Polygon always has rings (either exterior or interior ones),
the (sub)geometry type of those rings are skipped (LinearRing). The opposite
is true for a GeometryCollection, when the subgeometry types are not known beforehand.
"""

# Map GeoInterface type traits directly to their WKB UInt32 interpretation
const PointTraitCode = UInt32(1)
geometry_code(::GI.PointTrait) = PointTraitCode
const LineStringTraitCode = UInt32(2)
geometry_code(::GI.AbstractLineStringTrait) = LineStringTraitCode
const PolygonTraitCode = UInt32(3)
geometry_code(::GI.AbstractPolygonTrait) = PolygonTraitCode
const MultiPointTraitCode = UInt32(4)
geometry_code(::GI.MultiPointTrait) = MultiPointTraitCode
const MultiLineStringTraitCode = UInt32(5)
geometry_code(::GI.MultiLineStringTrait) = MultiLineStringTraitCode
const MultiPolygonTraitCode = UInt32(6)
geometry_code(::GI.MultiPolygonTrait) = MultiPolygonTraitCode
const GeometryCollectionTraitCode = UInt32(7)
geometry_code(::GI.GeometryCollectionTrait) = GeometryCollectionTraitCode

# bitflags for EWKB
const wkbZ = 0x80000000
const wkbM = 0x40000000
const wkbZM = wkbZ | wkbM
const wkbSRID = 0x20000000

# EWKB Z and M flags for `geom`. Three coordinates are XYZ, unless `geom` is measured and not 3D.
function wkbdimflags(type, geom)
    n = GI.ncoord(type, geom)
    n == 4 && return wkbZM
    n == 3 && return isxym(type, geom) ? wkbM : wkbZ
    return UInt32(0)
end
isxym(type, geom) = GI.ismeasured(type, geom) && !GI.is3d(type, geom)

# Fast little-endian readers using bitshifting (avoids reinterpret allocations)
@inline function read_uint32(data, offset)
    @inbounds UInt32(data[offset]) | UInt32(data[offset+1]) << 8 | UInt32(data[offset+2]) << 16 | UInt32(data[offset+3]) << 24
end

@inline function read_float64(data, offset)
    @inbounds reinterpret(Float64, UInt64(data[offset]) | UInt64(data[offset+1]) << 8 | UInt64(data[offset+2]) << 16 | UInt64(data[offset+3]) << 24 | UInt64(data[offset+4]) << 32 | UInt64(data[offset+5]) << 40 | UInt64(data[offset+6]) << 48 | UInt64(data[offset+7]) << 56)
end

"""
    getwkb(geom)

Retrieve the Well Known Binary (WKB) as `GeoFormatTypes.WellKnownBinary` for a `geom` that implements the GeoInterface.
Use `GeoFormatTypes.val` to get the Vector{UInt8} representation.
"""
function getwkb(geom)
    data = UInt8[]
    getwkb!(data, GI.geomtrait(geom), geom, true)
    return GFT.WellKnownBinary(GFT.Geom(), data)
end

"""
    getwkb!(data, type::T, geom, first::Bool)

Push WKB to `data` for a Pointlike `type` of `geom`.

`first` indicates whether we need to indicate the type in case this outer geometry or part of a GeometryCollection.
"""
function getwkb!(data::Vector{UInt8}, type::GI.PointTrait, geom, first::Bool)
    ncoord = GI.ncoord(type, geom)
    if first
        isempty(data) && sizehint!(data, 21)
        push!(data, 0x01)  # endianness
        append_uint8!(data, geometry_code(type) | wkbdimflags(type, geom))
    end
    for i in 1:ncoord
        append_uint8!(data, Float64(GI.getcoord(type, geom, i)))
    end
end

append_uint8!(data::Vector{UInt8}, value::Float64) = append_uint8!(data, reinterpret(UInt64, value))
function append_uint8!(data::Vector{UInt8}, value::UInt32)
    push!(data, value >> 0 & 0xff)
    push!(data, value >> 8 & 0xff)
    push!(data, value >> 16 & 0xff)
    push!(data, value >> 24 & 0xff)
end
function append_uint8!(data::Vector{UInt8}, value::UInt32, offset::Int)
    data[offset] = value >> 0 & 0xff
    data[offset+1] = value >> 8 & 0xff
    data[offset+2] = value >> 16 & 0xff
    data[offset+3] = value >> 24 & 0xff
end
function append_uint8!(data::Vector{UInt8}, value::UInt64)
    push!(data, value >> 0 & 0xff)
    push!(data, value >> 8 & 0xff)
    push!(data, value >> 16 & 0xff)
    push!(data, value >> 24 & 0xff)
    push!(data, value >> 32 & 0xff)
    push!(data, value >> 40 & 0xff)
    push!(data, value >> 48 & 0xff)
    push!(data, value >> 56 & 0xff)
end

"""
Push WKB to `data` for non Pointlike `type` of `geom`.

`first` indicates whether we need to indicate the type in case this outer geometry.
`repeat` indicates whether sub geometries need to indicate their type, in case `geom` is
a geometrycollection.
"""
function _getwkb!(data::Vector{UInt8}, type, geom, first::Bool, repeat::Bool)
    if first
        isempty(data) && sizehint!(data, 42)  # smallest non-point geometry is a line with 2 points
        push!(data, 0x01)  # endianness
        append_uint8!(data, geometry_code(type) | wkbdimflags(type, geom))
    end
    n = GI.ngeom(type, geom)
    append_uint8!(data, UInt32(n))
    for i in 1:n
        sgeom = GI.getgeom(type, geom, i)
        subtype = GI.geomtrait(sgeom)
        getwkb!(data, subtype, sgeom, repeat)
    end
end

function getwkb!(data::Vector{UInt8}, type::GI.AbstractGeometryTrait, geom, first::Bool)
    _getwkb!(data, type, geom, first, false)
end

function getwkb!(data::Vector{UInt8}, type::GI.AbstractGeometryCollectionTrait, geom, first::Bool)
    _getwkb!(data, type, geom, first, true)
end

getwkb!(data, ::Nothing, geom, first::Bool) = nothing  # empty geometry has unknown type

# Implement GeoInterface for WKB, as wrapped by GeoFormatTypes
const WKBtype = GFT.WellKnownBinary{GFT.Geom,<:AbstractVector{UInt8}}
struct Point end
struct Ring end

wrap(data::Vector{UInt8}) = GFT.WellKnownBinary(GFT.Geom(), data)
wrap(data::Base.CodeUnits{UInt8,String}) = GFT.WellKnownBinary(GFT.Geom(), data)
macro wkb_str(wkb)
    GFT.WellKnownBinary(GFT.Geom(), hex2bytes(wkb))
end

function check_endianness(data)
    first(data) == 0x01 || error("They are big and I am little... And that's not fair. We don't (yet) support big-endian WKB.")
end

GI.isgeometry(::WKBtype) = true
GI.isgeometry(::Type{<:GFT.WellKnownBinary}) = true

function GI.geomtrait(geom::WKBtype)
    check_endianness(geom.val)
    ewkbtype = read_uint32(geom.val, 2)
    wkbtype = (ewkbtype & 0xffff) % 1000

    if wkbtype == 1
        GI.PointTrait()
    elseif wkbtype == 2
        GI.LineStringTrait()
    elseif wkbtype == 3
        GI.PolygonTrait()
    elseif wkbtype == 4
        GI.MultiPointTrait()
    elseif wkbtype == 5
        GI.MultiLineStringTrait()
    elseif wkbtype == 6
        GI.MultiPolygonTrait()
    elseif wkbtype == 7
        GI.GeometryCollectionTrait()
    else
        error("unknown geometry type $wkbtype")
    end
end

# Whether `geom` has Z and M coordinates
function wkbdims(geom::WKBtype)
    check_endianness(geom.val)
    wkbtype = read_uint32(geom.val, 2)
    # ISO WKB adds 1000 for Z, 2000 for M and 3000 for ZM, EWKB sets bit flags
    isoTypeRange = (wkbtype & 0xffff) ÷ 1000
    hasz = isoTypeRange == 1 || isoTypeRange == 3 || (wkbtype & wkbZ) != 0
    hasm = isoTypeRange == 2 || isoTypeRange == 3 || (wkbtype & wkbM) != 0
    return hasz, hasm
end

function GI.ncoord(::GeometryTraits, geom::WKBtype)
    hasz, hasm = wkbdims(geom)
    return 2 + hasz + hasm
end

function GI.coordnames(::GeometryTraits, geom::WKBtype)
    hasz, hasm = wkbdims(geom)
    return hasz ? (hasm ? (:X, :Y, :Z, :M) : (:X, :Y, :Z)) : (hasm ? (:X, :Y, :M) : (:X, :Y))
end

# Faster than the generic method, for the points and rings of WKB geometries
function wkbdimflags(::GeometryTraits, geom::WKBtype)
    hasz, hasm = wkbdims(geom)
    return (hasz ? wkbZ : UInt32(0)) | (hasm ? wkbM : UInt32(0))
end

function GI.getcoord(::GI.PointTrait, geom::WKBtype, i)
    offset = headersize + (i - 1) * sizeof(Float64) + 1
    read_float64(geom.val, offset)
end

# Faster than the GeoInterface fallbacks, which look up the index in `coordnames`
GI.x(T::GI.PointTrait, geom::WKBtype) = GI.getcoord(T, geom, 1)
GI.y(T::GI.PointTrait, geom::WKBtype) = GI.getcoord(T, geom, 2)

function GI.getcoord(T::GI.PointTrait, geom::WKBtype)
    offset = 1
    data = @view geom.val[(headersize+offset):(headersize+offset+sizeof(Float64)*GI.ncoord(T, geom)-1)]
    reinterpret(Float64, data)
end

function wkblinecoordinates(data::AbstractVector{UInt8}, offset::Int, ncoord::Int)
    npoint = Int(read_uint32(data, offset))
    offset += numsize
    coordinates = Vector{Vector{Float64}}(undef, npoint)
    for i in 1:npoint
        point = Vector{Float64}(undef, ncoord)
        for j in 1:ncoord
            point[j] = read_float64(data, offset)
            offset += sizeof(Float64)
        end
        coordinates[i] = point
    end
    return coordinates, offset
end

function GI.coordinates(T::GI.AbstractLineStringTrait, geom::WKBtype)
    coordinates, _ = wkblinecoordinates(
        geom.val,
        headersize + 1,
        GI.ncoord(T, geom),
    )
    return coordinates
end

function GI.coordinates(T::GI.PolygonTrait, geom::WKBtype)
    ncoord = GI.ncoord(T, geom)
    nrings = Int(GI.ngeom(T, geom))
    coordinates = Vector{Vector{Vector{Float64}}}(undef, nrings)
    offset = headersize + numsize + 1
    for i in 1:nrings
        coordinates[i], offset = wkblinecoordinates(geom.val, offset, ncoord)
    end
    return coordinates
end

GI.ngeom(::Point, geom::WKBtype) = 0
GI.ngeom(::Ring, geom::WKBtype) = read_uint32(geom.val, 1)
GI.ngeom(::GI.PointTrait, geom::WKBtype) = 0
GI.ngeom(::GI.AbstractGeometryTrait, geom::WKBtype) = read_uint32(geom.val, headersize + 1)

# GDAL and GEOS write an empty point as a point with NaN coordinates
GI.isempty(T::GI.PointTrait, geom::WKBtype) = all(isnan, GI.getcoord(T, geom))
GI.isempty(T::GI.AbstractGeometryTrait, geom::WKBtype) = GI.ngeom(T, geom) == 0


# Two issues to solve, subgeometries in WKB & WKT are not "complete".
# They forego their TYPE in WKT, or skip the endianness and type in WKB.
# So here we need to add that to LinearRings and Points.
# Otherwise, there's an issue with finding the `i`th geometry.
function GI.getgeom(
    T::GI.AbstractGeometryCollectionTrait,
    geom::WKBtype,
    i::Integer,
)
    size = headersize + numsize
    offset = 0  # size of geom at i
    for _ in 1:i
        tgeom = GFT.WellKnownBinary(GFT.Geom(), view(geom.val, (size+1):lastindex(geom.val)))
        offset = typesize(GI.geomtrait(tgeom), tgeom, GI.ncoord(T, geom))
        size += offset
    end
    return GFT.WellKnownBinary(gftgeom, @view geom.val[(size-offset+1):size])
end

struct WKBGeometries{T,G}
    type::T
    geom::G
    ncoord::Int
end

Base.IteratorSize(::Type{<:WKBGeometries}) = Base.SizeUnknown()

function wkbchildtrait(::GI.GeometryCollectionTrait, geom::WKBtype)
    return GI.geomtrait(geom)
end

function wkbchildtrait(T::GI.AbstractGeometryCollectionTrait, ::WKBtype)
    return wkbsubtype(T)
end

function wkbchildsize(iter::WKBGeometries, child::WKBtype)
    return typesize(wkbchildtrait(iter.type, child), child, iter.ncoord)
end

function wkbchildsize(
    iter::WKBGeometries{T},
    child::WKBtype,
) where {T<:GI.GeometryCollectionTrait}
    return typesize(wkbchildtrait(iter.type, child), child)
end

function Base.iterate(iter::WKBGeometries)
    n = Int(GI.ngeom(iter.type, iter.geom))
    n == 0 && return nothing
    return iterate(iter, (headersize + numsize + 1, n))
end

function Base.iterate(iter::WKBGeometries, state::Tuple{Int,Int})
    offset, remaining = state
    remaining == 0 && return nothing

    data = @view iter.geom.val[offset:lastindex(iter.geom.val)]
    child = GFT.WellKnownBinary(gftgeom, data)
    size = wkbchildsize(iter, child)
    return GFT.WellKnownBinary(gftgeom, @view data[1:size]), (offset + size, remaining - 1)
end

GI.getgeom(T::GI.AbstractGeometryCollectionTrait, geom::WKBtype) =
    WKBGeometries(T, geom, Int(GI.ncoord(T, geom)))

# LineStrings do have multiple points without their endianess and type prefix set
function GI.getgeom(
    T::GI.LineStringTrait,
    geom::WKBtype,
    i::Integer,
)
    ncoord = GI.ncoord(T, geom)
    GI.getgeom(T, geom, i, ncoord)
end

function GI.getgeom(
    T::GI.LineStringTrait,
    geom::WKBtype,
    i::Integer,
    ncoord::Integer,
)
    pointsize = sizeof(Float64) * ncoord  # Point size is constant for LineString
    src_offset = headersize + numsize + (i - 1) * pointsize + 1
    wkbtype = geometry_code(GI.PointTrait()) | wkbdimflags(T, geom)

    data = Vector{UInt8}(undef, 1 + sizeof(UInt32) + pointsize)
    data[1] = geom.val[1]
    append_uint8!(data, wkbtype, 2)
    copyto!(data, 1 + sizeof(UInt32) + 1, geom.val, src_offset, pointsize)
    return GFT.WellKnownBinary(GFT.Geom(), data)
end

# Polygons do have multiple rings without their endianess and type prefix set
function GI.getgeom(
    T::GI.PolygonTrait,
    geom::WKBtype,
    i::Integer,
)
    size = headersize + numsize
    offset = 0  # size of geom at i
    ncoord = GI.ncoord(T, geom)
    for _ in 1:i
        offset = typesize(wkbsubtype(T), GFT.WellKnownBinary(GFT.Geom(), view(geom.val, (size+1):lastindex(geom.val))), ncoord)
        size += offset
    end
    wkbtype = geometry_code(GI.LineStringTrait()) | wkbdimflags(T, geom)

    data = Vector{UInt8}(undef, 1 + sizeof(UInt32) + offset)
    data[1] = geom.val[1]
    append_uint8!(data, wkbtype, 2)
    copyto!(data, 1 + sizeof(UInt32) + 1, geom.val, size - offset + 1, offset)
    return GFT.WellKnownBinary(GFT.Geom(), data)
end

Base.getindex(wkb::GFT.WellKnownBinary{GFT.Geom,T}, i) where {T} = GFT.WellKnownBinary(gftgeom, wkb.val[i])
Base.lastindex(wkb::GFT.WellKnownBinary{GFT.Geom,T}) where {T} = lastindex(wkb.val)

wkbsubtype(::Ring) = Point()
wkbsubtype(::GI.PointTrait) = Point()
wkbsubtype(::GI.LineStringTrait) = Point()
wkbsubtype(::GI.PolygonTrait) = Ring()
wkbsubtype(::GI.MultiPointTrait) = GI.PointTrait()
wkbsubtype(::GI.MultiLineStringTrait) = GI.LineStringTrait()
wkbsubtype(::GI.MultiPolygonTrait) = GI.PolygonTrait()

const headersize = 1 + 4
const numsize = 4
typesize(::Point, geom, n=2) = sizeof(Float64) * n
typesize(T::Ring, geom, n::Integer) = numsize + GI.ngeom(T, geom) * typesize(wkbsubtype(T), geom, n)
typesize(T::GI.PointTrait, geom) = headersize + typesize(wkbsubtype(T), geom, GI.ncoord(T, geom))
typesize(T::GI.PointTrait, geom, n::Integer) = headersize + typesize(wkbsubtype(T), geom, n)
typesize(T::GI.LineStringTrait, geom) = headersize + numsize + GI.ngeom(T, geom) * typesize(wkbsubtype(T), geom, GI.ncoord(T, geom))
typesize(T::GI.LineStringTrait, geom, n::Integer) = headersize + numsize + GI.ngeom(T, geom) * typesize(wkbsubtype(T), geom, n)
function typesize(T::GI.AbstractGeometryTrait, geom)
    size = headersize + numsize
    for _ in 1:GI.ngeom(T, geom)
        size += typesize(wkbsubtype(T), GFT.WellKnownBinary(GFT.Geom(), view(geom.val, (size+1):lastindex(geom))), GI.ncoord(T, geom))
    end
    return size
end
function typesize(T::GI.AbstractGeometryTrait, geom, n::Integer)
    size = headersize + numsize
    for _ in 1:GI.ngeom(T, geom)
        size += typesize(wkbsubtype(T), GFT.WellKnownBinary(GFT.Geom(), view(geom.val, (size+1):lastindex(geom))), n)
    end
    return size
end
function typesize(T::GI.GeometryCollectionTrait, geom, n::Integer=GI.ncoord(T, geom))
    size = headersize + numsize
    for _ in 1:GI.ngeom(T, geom)
        tgeom = GFT.WellKnownBinary(GFT.Geom(), view(geom.val, (size+1):lastindex(geom)))
        size += typesize(GI.geomtrait(tgeom), tgeom, n)
    end
    return size
end

GI.asbinary(::GI.AbstractGeometryTrait, geom) = WellKnownGeometry.getwkb(geom)

# coordtype implementation - WellKnownGeometry always uses Float64
if :coordtype in names(GI; all=true)
    GI.coordtype(::GI.AbstractGeometryTrait, geom::WKBtype) = Float64
end
