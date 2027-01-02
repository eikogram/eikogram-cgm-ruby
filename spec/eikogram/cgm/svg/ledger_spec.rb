# frozen_string_literal: true

require "spec_helper"

RSpec.describe "CGM to SVG loss ledger", type: :feature do
  def convert(body)
    document = Eikogram::Cgm.parse_cleartext(<<~CGM)
      BEGMF 'm'; BEGPIC 'p'; BEGPICBODY;
      #{body}
      ENDPIC; ENDMF;
    CGM
    Eikogram::Cgm::Svg.convert(document)
  end

  let(:source) do
    <<~CGM
      BEGMF 'm'; MFDESC 'desc'; BEGPIC 'p'; BEGPICBODY;
      CLIP ON; MARKERSIZE 2; CIRCLE 1 1 1; CIRCLE 2 2 1; LINE 0 0 1 1;
      ENDPIC; ENDMF;
    CGM
  end

  let(:pictures) do
    Eikogram::Cgm.parse_cleartext(<<~CGM)
      BEGMF 'm'; BEGPIC 'a'; VDCEXT 0 0 100 100; BEGPICBODY;
      LINECOLR 0; LINE 1 1 2 2; ENDPIC;
      BEGPIC 'b'; BEGPICBODY; LINE 0 0 1 1; ENDPIC; ENDMF;
    CGM
  end

  it "records each unsupported occurrence in order with its source identity" do
    result = Eikogram::Cgm.parse_cleartext(source).to_svg
    expect(result.losses.map(&:name))
      .to eq(["METAFILE DESCRIPTION", "CLIP INDICATOR", "MARKER SIZE",
              "CIRCLE", "CIRCLE"])
    expect(result.losses.map(&:offset))
      .to eq(%w[MFDESC CLIP MARKERSIZE CIRCLE].map { |s| source.index(s) } +
             [source.rindex("CIRCLE")])
    expect(result.losses[2]).to have_attributes(element_class: 5, identifier: 7,
                                                reason: "unsupported attribute")
    expect(result.svg).to include("<polyline")
  end

  it "reports unsupported values even on recognized attributes" do
    result = convert(<<~CGM)
      LINETYPE 100; LINECOLR 19; INTSTYLE HATCH; HATCHINDEX 1;
      EDGEWIDTH -1; EDGETYPE 22; EDGEVIS ON; LINE 0 0 1 1;
    CGM
    expect(result.losses.map(&:name)).to eq(["LINE TYPE", "LINE COLOUR",
                                             "INTERIOR STYLE", "HATCH INDEX",
                                             "EDGE WIDTH", "EDGE TYPE"])
    expect(result.losses.map(&:reason)).to include("unresolved colour index 19",
                                                   "unsupported hatch interior")
    expect(result.svg).to include('stroke="#000000"')
  end

  it "reports out-of-range components and keeps the last colour" do
    result = Eikogram::Cgm.parse_cleartext(<<~CGM).to_svg
      BEGMF 'm'; COLRPREC 63; BEGPIC 'p'; COLRMODE DIRECT; BEGPICBODY;
      LINECOLR 0 63 0; LINECOLR 64 0 0; LINE 0 0 1 1; ENDPIC; ENDMF;
    CGM
    expect(result.losses.map(&:name)).to eq(["LINE COLOUR"])
    expect(result.losses.first.reason).to include("63")
    expect(result.svg).to include('stroke="#00ff00"')
  end

  it "reports malformed and unknown elements without losing later lines" do
    builder = CgmBuilder.new.begin_metafile("m").begin_picture("p")
    builder.begin_picture_body.element(15, 99, "abc").element(5, 4, "")
    builder.element(4, 8, [1, 2, 4].pack("n*")).polyline([[0, 1], [2, 3]])
    document = Eikogram::Cgm.parse(builder.end_picture.end_metafile.octets)
    result = document.to_svg
    expect(result.losses.map(&:name))
      .to eq(["CLASS 15 ELEMENT 99", "LINE COLOUR", "POLYGON SET"])
    expect(result.losses.map(&:offset))
      .to eq(document.elements[3..5].map(&:offset))
    expect(result.losses.last.reason).to eq(document.errors.last.message)
    expect(result.svg).to include("<polyline")
  end

  it "declares degenerate descriptors and incomplete primitives" do
    # Binary input: the clear-text reader rejects an unpaired endpoint itself.
    builder = CgmBuilder.new.begin_metafile("m").begin_picture("p")
    builder.vdc_extent(1, 1, 1, 2).scaling_mode(1, 0).begin_picture_body
    builder.element(4, 2, [0, 0, 1, 1, 2, 2].pack("n*"))
    builder.element(4, 8, [0, 0, 1, 1, 1, 3].pack("n*"))
    document = Eikogram::Cgm.parse(builder.end_picture.end_metafile.octets)
    expect(document.errors).to be_empty
    result = document.to_svg
    expect(result.losses.map(&:name))
      .to eq(["VDC EXTENT", "SCALING MODE", "DISJOINT POLYLINE", "POLYGON SET"])
    expect(result.losses[2].reason).to eq("expected pairs of points")
    expect(result.svg).to include('viewBox="0 0 32767 32767">')
    expect(result.svg).not_to include("<path")
  end

  it "accounts for unselected pictures without leaking their style or extent" do
    result = pictures.to_svg(picture: 1)
    expect(result.losses.map(&:name))
      .to eq(["BEGIN PICTURE", "VDC EXTENT", "BEGIN PICTURE BODY",
              "LINE COLOUR", "POLYLINE", "END PICTURE"])
    expect(result.svg).to include('viewBox="0 0 32767 32767"',
                                  'stroke="#000000"')
    expect(pictures.to_svg.svg).to include('stroke="#ffffff"')
  end

  it "rejects a picture index that cannot select a picture" do
    expect { pictures.to_svg(picture: 0.5) }.to raise_error(IndexError)
    expect { pictures.to_svg(picture: 2) }.to raise_error(IndexError)
  end

  context "with drawing elements between pictures" do
    let(:document) do
      Eikogram::Cgm.parse_cleartext(<<~CGM)
        BEGMF 'm'; BEGPIC 'a'; VDCEXT 0 0 10 10; BEGPICBODY;
        LINE 0 0 1 1; ENDPIC; LINETYPE 2; LINE 5 5 6 6;
        BEGPIC 'b'; VDCEXT 0 0 20 20; BEGPICBODY; LINE 2 2 3 3; ENDPIC; ENDMF;
      CGM
    end

    it "keeps the second picture's line solid" do
      expect(document.to_svg(picture: 1).svg).not_to include("stroke-dasharray")
    end

    ["0,10 1,9", "2,18 3,17"].each_with_index do |points, picture|
      it "renders only picture #{picture}'s own line" do
        svg = document.to_svg(picture:).svg
        expect(svg.scan(/points="([^"]*)"/).flatten).to eq([points])
      end

      it "records both stray elements when selecting picture #{picture}" do
        losses = document.to_svg(picture:).losses
        stray = losses.select { |loss| loss.reason == "outside any picture" }
        expect(stray.map { |loss| [loss.name, loss.offset] })
          .to eq([["LINE TYPE", 75], ["POLYLINE", 87]])
      end
    end
  end

  it "keeps picture descriptors before and after a picture out of its SVG" do
    result = Eikogram::Cgm.parse_cleartext(<<~CGM).to_svg
      BEGMF 'm'; SCALEMODE METRIC 0.5; BEGPIC 'a'; VDCEXT 0 0 10 10;
      BEGPICBODY; LINE 0 0 1 1; ENDPIC; VDCEXT 0 0 5 5; ENDMF;
    CGM
    expect(result.svg).to include('viewBox="0 0 10 10">')
    expect(result.losses.map(&:name)).to eq(["SCALING MODE", "VDC EXTENT"])
  end

  it "still renders a stream with no picture delimiters" do
    source = "BEGMF 'm'; LINETYPE 2; LINE 0 0 1 1; ENDMF;"
    result = Eikogram::Cgm.parse_cleartext(source).to_svg
    expect(result.svg).to include("<polyline", "stroke-dasharray")
    expect(result.losses).to be_empty
  end
end
