import WellKnownGeometry as WKG
import GeoFormatTypes as GFT
import GeoInterface as GI
using Test
import ArchGDAL
import LibGEOS
import Extents

@testset "WellKnownGeometry.jl" begin

    coord = [1.1, 2.2]
    coord3 = [1.1, 2.2, 3.3]
    lcoord = [3.3, 4.4]
    lcoord3 = [3.3, 4.4, 5.5]
    ring = [(0.1, 0.2), (0.3, 0.4), (0.1, 0.2)]
    ring3 = [(0.1, 0.2, 0.3), (0.3, 0.4, 0.5), (0.1, 0.2, 0.3)]
    coords = [[Tuple(coord), Tuple(lcoord), Tuple(coord)], ring]
    coords3 = [[Tuple(coord3), Tuple(lcoord3), Tuple(coord3)], ring3]

    for (type, geom, broken, threed) in (
        ("Point", ArchGDAL.createpoint(coord), false, false),
        ("PointZ", ArchGDAL.createpoint(coord3), true, true),
        ("LineString", ArchGDAL.createlinestring(coord, lcoord), false, false),
        ("LineStringZ", ArchGDAL.createlinestring(coord3, lcoord3, lcoord3), true, true),
        ("Polygon", ArchGDAL.createpolygon(coords), false, false),
        ("PolygonZ", ArchGDAL.createpolygon(coords3), true, true),
        ("MultiPoint", ArchGDAL.createmultipoint([coord, lcoord]), false, false),
        ("MultiPointZ", ArchGDAL.createmultipoint([coord3, lcoord3]), true, true),
        ("MultiLineString", ArchGDAL.createmultilinestring([[coord, lcoord], [coord, lcoord]]), false, false),
        ("MultiLineStringZ", ArchGDAL.createmultilinestring([[coord3, lcoord3], [coord3, lcoord3]]), true, true),
        ("MultiPolygon", ArchGDAL.createmultipolygon([coords, coords]), false, false),
        ("MultiPolygonZ", ArchGDAL.createmultipolygon([coords3, coords3]), true, true),
        ("Empty", ArchGDAL.createpoint(), false, false),
        ("Empty Multi", ArchGDAL.createmultipolygon(), false, false)
    )
        ArchGDAL.is3d(geom) == threed || (@warn "Creation of $type is broken"; continue)
        @testset "$type" begin
            @testset "WKB" begin
                wkb = GFT.val(WKG.getwkb(geom))
                wkbc = ArchGDAL.toWKB(geom)
                @test length(wkb) == length(wkbc)
                @test all(wkb .== wkbc)
                ArchGDAL.fromWKB(wkb)
                gwkb = GFT.WellKnownBinary(GFT.Geom(), wkb)
                if !occursin("Empty", type)  # broken on ArchGDAL
                    @test GI.ncoord(gwkb) == GI.ncoord(geom)
                end
                @test GI.coordinates(gwkb) == GI.coordinates(geom)
            end
            @testset "WKT" begin
                gwkt = WKG.getwkt(geom)
                wkt = GFT.val(gwkt)
                wktc = ArchGDAL.toWKT(geom)
                if broken
                    @test_broken wkt == wktc
                else
                    @test wkt == wktc
                end
                # Test validity by reading it again
                ArchGDAL.fromWKT(wkt)
                if !occursin("Empty", type)  # broken on ArchGDAL
                    @test GI.ncoord(gwkt) == GI.ncoord(geom)
                    @test GI.coordinates(gwkt) == GI.coordinates(geom)
                end
            end
        end
    end

    @testset "GeometryCollection" begin
        ArchGDAL.creategeomcollection() do collection
            for g in [
                ArchGDAL.createpoint(-122.23, 47.09),
                ArchGDAL.createlinestring([(-122.60, 47.14), (-122.48, 47.23)]),
            ]
                ArchGDAL.addgeom!(collection, g)
            end

            @testset "WKB" begin
                wkb = WKG.getwkb(collection)
                wkbc = ArchGDAL.toWKB(collection)
                @test length(GFT.val(wkb)) == length(wkbc)
                @test all(GFT.val(wkb) .== wkbc)
                collection = ArchGDAL.fromWKB(GFT.val(wkb))
                @test all(GI.coordinates(wkb) .== GI.coordinates(collection))
            end
            @testset "WKT" begin
                wkt = WKG.getwkt(collection)
                wktc = ArchGDAL.toWKT(collection)
                @test GFT.val(wkt) == wktc
                collection = ArchGDAL.fromWKT(GFT.val(wkt))
                @test all(GI.coordinates(wkt) .== GI.coordinates(collection))
            end
        end
    end

    @testset "isempty" begin
        # GDAL and GEOS write POINT EMPTY as a point with NaN coordinates
        @test GI.isempty(WKG.wkb"0101000000000000000000F87F000000000000F87F")
        @test GI.isempty(WKG.wkb"01E9030000000000000000F87F000000000000F87F000000000000F87F")
        @test !GI.isempty(WKG.getwkb(GI.Point(1.0, 2.0)))
        @test !GI.isempty(WKG.getwkb(GI.Point(NaN, 2.0)))
        @test GI.isempty(WKG.wkb"010200000000000000")  # LINESTRING EMPTY
        @test !GI.isempty(WKG.wkb"0104000000010000000101000000000000000000F87F000000000000F87F")  # MULTIPOINT (EMPTY)
        @test GFT.val(WKG.getwkt(WKG.wkb"0101000000000000000000F87F000000000000F87F")) == "POINT EMPTY"

        @test GI.isempty(WKG.wkt"POINT EMPTY")
        @test GI.isempty(WKG.wkt"POINT Z EMPTY")
        @test GI.isempty(WKG.wkt"POINT (NaN NaN)")
        @test !GI.isempty(WKG.wkt"POINT (1 2)")
        @test GI.isempty(WKG.wkt"LINESTRING EMPTY")
        @test !GI.isempty(WKG.wkt"LINESTRING (1 2, 3 4)")
        @test !GI.isempty(WKG.wkt"GEOMETRYCOLLECTION (POINT EMPTY)")
    end

    @testset "Nested GeometryCollection" begin
        inner = GI.GeometryCollection([GI.Point(1.0, 2.0), GI.LineString([(1.0, 2.0), (3.0, 4.0)])])
        collection = GI.GeometryCollection([inner, GI.Point(5.0, 6.0)])
        @test GI.coordinates(WKG.getwkb(collection)) == GI.coordinates(collection)
        @test GI.coordinates(WKG.getwkt(collection)) == GI.coordinates(collection)
    end

    @testset "GeoInterface" begin
        wkt = GFT.WellKnownText(GFT.Geom(), "wkt")
        wkb = GFT.WellKnownBinary(GFT.Geom(), [0x0])

        @test GI.isgeometry(wkt)
        @test GI.isgeometry(typeof(wkt))
        @test GI.isgeometry(wkb)
        @test GI.isgeometry(typeof(wkb))

        wkt = GFT.WellKnownText(GFT.Geom(), "POINT (30 10)")
        @test GI.testgeometry(wkt)
        @test GI.coordinates(wkt) == [30.0, 10.0]

        wkt = GFT.WellKnownText(GFT.Geom(), "POINT Z (30 10 1)")
        @test GI.testgeometry(wkt)
        @test GI.coordinates(wkt) == [30.0, 10.0, 1.0]

        wkt = GFT.WellKnownText(GFT.Geom(), "POINTZ (30 10 1)")
        @test GI.testgeometry(wkt)
        @test GI.coordinates(wkt) == [30.0, 10.0, 1.0]

        wkt = GFT.WellKnownText(GFT.Geom(), "POINT M (30 10 1)")
        @test GI.testgeometry(wkt)
        @test GI.coordinates(wkt) == [30.0, 10.0, 1.0]

        wkt = GFT.WellKnownText(GFT.Geom(), "POINT ZM (30 10 1 2)")
        @test GI.testgeometry(wkt)
        @test GI.coordinates(wkt) == [30.0, 10.0, 1.0, 2.0]

        wkt = GFT.WellKnownText(GFT.Geom(), "POINTZM (30 10 1 2)")
        @test GI.testgeometry(wkt)
        @test GI.coordinates(wkt) == [30.0, 10.0, 1.0, 2.0]
        @test (GI.x(wkt), GI.y(wkt), GI.z(wkt), GI.m(wkt)) == (30.0, 10.0, 1.0, 2.0)

        wkb = WKG.getwkb((30.0, 10.0, 1.0, 2.0))
        @test (GI.x(wkb), GI.y(wkb), GI.z(wkb), GI.m(wkb)) == (30.0, 10.0, 1.0, 2.0)
        wkb = WKG.getwkb((30.0, 10.0))
        @test (GI.x(wkb), GI.y(wkb)) == (30.0, 10.0)

        wkt = GFT.WellKnownText(GFT.Geom(), "LINESTRING (30.0 10.0, 10.0 30.0, 40.0 40.0)")
        @test GI.testgeometry(wkt)
        @test GI.coordinates(wkt) == [[30.0, 10.0], [10.0, 30.0], [40.0, 40.0]]
    end

    @testset "LibGEOS" begin
        p = LibGEOS.readgeom("POLYGON Z ((0.5 0.5 0.5,1.5 0.5 0.5,1.5 1.5 0.5,0.5 0.5 0.5))")
        # LibGEOS has a space between points
        @test replace(GFT.val(WKG.getwkt(p)), " " => "") == replace(LibGEOS.writegeom(p), " " => "")
        wkbwriter = LibGEOS.WKBWriter(LibGEOS.get_global_context())
        @test_broken WKG.getwkb(p) == LibGEOS.writegeom(p, wkbwriter)  # LibGEOS doesn't provide 3D type
    end

    @testset "ZM" begin
        wkb = GFT.WellKnownBinary(GFT.Geom(),
            [
                0x01,
                0x01,
                0x00,
                0x00,
                0x80,
                0x00,
                0x00,
                0x00,
                0x00,
                0x00,
                0x00,
                0xf0,
                0x3f,
                0x00,
                0x00,
                0x00,
                0x00,
                0x00,
                0x00,
                0xf0,
                0x3f,
                0x00,
                0x00,
                0x00,
                0x00,
                0x00,
                0x00,
                0xf0,
                0x3f,
            ])
        @test GI.isgeometry(wkb)
        @test GI.geomtrait(wkb) == GI.PointTrait()
        @test GI.ncoord(wkb) == 3
        @test GI.coordinates(wkb) == [1.0, 1.0, 1.0]

        wkt = GFT.WellKnownText(GFT.Geom(), "POINTM (1 1 1)")
        @test GI.isgeometry(wkt)
        @test GI.geomtrait(wkt) == GI.PointTrait()
        @test GI.ncoord(wkt) == 3
        @test GI.coordinates(wkt) == [1.0, 1.0, 1.0]

        wkt = GFT.WellKnownText(GFT.Geom(), "POINTZM (1 1 1 1)")
        @test GI.isgeometry(wkt)
        @test GI.geomtrait(wkt) == GI.PointTrait()
        @test GI.ncoord(wkt) == 4
        @test GI.coordinates(wkt) == [1.0, 1.0, 1.0, 1.0]

        # Make sure we can roundtrip
        wkb = WKG.getwkb(WKG.wkt"POINTZM(1 1 1 1)")
        @test GI.ncoord(wkb) == 4

        # M without Z is not XYZ
        wkt = WKG.wkt"LINESTRING M (1 2 3, 4 5 6)"
        wkb = WKG.getwkb(wkt)
        isowkb = GFT.WellKnownBinary(GFT.Geom(), ArchGDAL.toISOWKB(ArchGDAL.fromWKT(GFT.val(wkt))))
        for geom in (wkt, wkb, isowkb)
            @test GI.ncoord(geom) == 3
            @test !GI.is3d(geom)
            @test GI.ismeasured(geom)
            point = GI.getpoint(geom, 2)
            @test !GI.is3d(point)
            @test GI.ismeasured(point)
            @test GI.m(point) == 6.0
        end
        @test GFT.val(WKG.getwkt(isowkb)) == "LINESTRING M (1.0 2.0 3.0,4.0 5.0 6.0)"
        @test ArchGDAL.ismeasured(ArchGDAL.fromWKB(GFT.val(wkb)))
        @test !ArchGDAL.is3d(ArchGDAL.fromWKB(GFT.val(wkb)))
        point = GI.Point{false,true}((1.0, 2.0, 3.0))
        @test GFT.val(WKG.getwkt(point)) == "POINT M (1.0 2.0 3.0)"
        @test GI.ismeasured(WKG.getwkb(point))
    end

    @testset "Number types" begin
        @test GFT.val(WKG.getwkb((1.0, 2.0))) == GFT.val(WKG.getwkb((1.0f0, 2.0f0)))
    end

    @testset "Oddities" begin
        # Without a space
        wkt = GFT.WellKnownText(GFT.Geom(), "POINT(30 10)")
        @test GI.testgeometry(wkt)
    end

    @testset "GeoInterface piracy" begin
        @test GI.astext((1.0, 2.0)) == GFT.WellKnownText(GFT.Geom(), "POINT (1.0 2.0)")
        @test GI.asbinary((1.0, 2.0)).val == UInt8[
            0x01,
            0x01,
            0x00,
            0x00,
            0x00,
            0x00,
            0x00,
            0x00,
            0x00,
            0x00,
            0x00,
            0xf0,
            0x3f,
            0x00,
            0x00,
            0x00,
            0x00,
            0x00,
            0x00,
            0x00,
            0x40]
    end

    @testset "Simple wrapper Polygon #37" begin
        GI.astext(GI.Polygon([GI.LinearRing([(50, 60), (50, 61), (51, 61), (51, 60), (50, 60)])]))
        GI.asbinary(GI.Polygon([GI.LinearRing([(50, 60), (50, 61), (51, 61), (51, 60), (50, 60)])]))
    end

    @testset "Subtypes of LineString and Polygon" begin
        # Written as their general type
        line = GI.Line([(1.0, 2.0), (3.0, 4.0)])
        @test GI.astext(line).val == "LINESTRING (1.0 2.0,3.0 4.0)"
        @test GI.asbinary(line).val == GI.asbinary(GI.LineString([(1.0, 2.0), (3.0, 4.0)])).val
        triangle = ArchGDAL.fromWKT("TRIANGLE ((0 0,1 0,0 1,0 0))")
        @test GI.geomtrait(triangle) == GI.TriangleTrait()
        @test GFT.val(WKG.getwkt(triangle)) == "POLYGON ((0.0 0.0,1.0 0.0,0.0 1.0,0.0 0.0))"
        @test GI.geomtrait(WKG.getwkb(triangle)) == GI.PolygonTrait()
        ext = Extents.Extent(X=(1.0, 3.0), Y=(2.0, 5.0))
        @test GI.geomtrait(ext) == GI.RectangleTrait()
        @test GI.astext(ext).val == "POLYGON ((1.0 2.0,3.0 2.0,3.0 5.0,1.0 5.0,1.0 2.0))"
        @test GI.asbinary(ext).val == GI.asbinary(GI.Polygon([GI.getexterior(ext)])).val
    end

    @testset "LinearRing #36" begin
        rings = GI.astext(GI.LinearRing([(50, 60), (50, 61), (51, 61), (51, 60), (50, 60)]))
        @test GI.geomtrait(rings) == GI.LinearRingTrait()
        ringb = GI.asbinary(GI.LinearRing([(50, 60), (50, 61), (51, 61), (51, 60), (50, 60)]))
        @test GI.geomtrait(ringb) == GI.LineStringTrait()
        @test GI.coordinates(rings) == GI.coordinates(ringb)
    end

    @testset "Wrapping" begin
        wkta = WKG.wrap("POINT (30 10)")
        wktb = WKG.wkt"POINT (30 10)"
        @test wkta == wktb

        wkba = WKG.wrap([0x01, 0x01, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x3e, 0x40, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x24, 0x40])
        wkbb = WKG.wrap(b"\x01\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x3e\x40\x00\x00\x00\x00\x00\x00\x24\x40")
        wkbc = WKG.wkb"01010000000000000000003e400000000000002440"
        @test wkba == wkbb == wkbc
    end

    @testset "Sequential collection access" begin
        for (ncoord, coordinates) in ((2, [coord, lcoord]), (3, [coord3, lcoord3]))
            multipoint = WKG.getwkb(GI.MultiPoint(coordinates))
            geometries = GI.getgeom(GI.geomtrait(multipoint), multipoint)
            @test geometries isa WKG.WKBGeometries
            @test geometries.ncoord == ncoord
            children = collect(geometries)
            @test GI.coordinates.(children) == coordinates
            @test GFT.val(children[1]) == GFT.val(WKG.getwkb(coordinates[1]))

            multipoint = WKG.getwkt(GI.MultiPoint(coordinates))
            geometries = GI.getgeom(GI.geomtrait(multipoint), multipoint)
            @test geometries isa WKG.WKTGeometries
            @test geometries.ncoord == ncoord
            @test GI.coordinates.(collect(geometries)) == coordinates
        end
    end

    @testset "WKT indexed coordinate access" begin
        point = WKG.wkt"POINT (1.1 2.2 3.3)"
        GI.getcoord(GI.PointTrait(), point, 1)  # warmup
        @test GI.getcoord(GI.PointTrait(), point, 1) == 1.1
        @test (@allocated GI.getcoord(GI.PointTrait(), point, 1)) <= 320
    end

    @testset "Allocation" begin
        ring(n) = GI.LinearRing([(Float64(i), Float64(i)) for i in 1:n])
        mpoly(k) = GI.MultiPolygon([GI.Polygon([ring(100_000 ÷ k)]) for _ in 1:k])  # 100k vertices total

        # Count allocations, as the number of bytes varies for the same call since Julia 1.13
        nallocs(geom) = (GC.gc(true); @allocations WKG.getwkb(geom))
        nallocs(mpoly(1))  # warmup
        a = nallocs(mpoly(1))
        @test a < 50  # only to grow the output, not per point
        for k in (25, 50, 100)
            @test nallocs(mpoly(k)) == a
        end

        mp = mpoly(100)
        WKG.getwkt(mp)  # warmup
        @test (@allocated WKG.getwkt(mp)) < 10_000_000

        mp = GI.MultiPolygon([GI.Polygon([ring(100)]) for _ in 1:100])
        wkt = WKG.getwkt(mp)
        GI.coordinates(wkt)  # warmup
        @test (@allocated GI.coordinates(wkt)) < 9_000_000

        wkb = WKG.getwkb(mp)
        GI.coordinates(wkb)  # warmup
        @test (@allocated GI.coordinates(wkb)) < 1_500_000
    end
end
