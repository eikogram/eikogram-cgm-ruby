# frozen_string_literal: true

require "spec_helper"

RSpec.describe "CGM to SVG geometry", type: :feature do
  def convert(body, descriptors: "", extent: "0 0 100 50")
    document = Eikogram::Cgm.parse_cleartext(<<~CGM)
      BEGMF 'test'; BEGPIC 'p'; VDCEXT #{extent};
      COLRMODE DIRECT; #{descriptors} BEGPICBODY;
      #{body}
      ENDPIC; ENDMF;
    CGM
    result = document.to_svg
    expect(result.losses).to be_empty
    result.svg
  end

  it "maps an offset extent and a styled polyline into a metric viewport" do
    svg = convert("LINECOLR 255 0 16; LINETYPE 2; LINEWIDTH 3;" \
                  "LINE (-10,-5) (0,15) (90,45);",
                  descriptors: "SCALEMODE METRIC 0.25; LINEWIDTHMODE ABS;",
                  extent: "-10 -5 90 45")
    expect(svg).to eq(<<~SVG)
      <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 50" width="25mm" height="12.5mm">
      <polyline points="0,50 10,30 100,0" fill="none" stroke="#ff0010" stroke-width="3" stroke-dasharray="12 6"/>
      </svg>
    SVG
  end

  it "honours reversed axes without applying an abstract scale factor" do
    svg = convert("LINE 90 45 0 15 -10 -5;",
                  extent: "90 45 -10 -5", descriptors: "SCALEMODE ABSTRACT 2;")
    expect(svg).to include('viewBox="0 0 100 50">', 'points="0,50 90,20 100,0"')
  end

  it "keeps fractional coordinates and scaled widths in SVG number syntax" do
    svg = Eikogram::Cgm.parse_cleartext(ClearTextFixtures.real_vdc).to_svg.svg
    expect(svg).to include('viewBox="0 0 10.5 4.25"',
                           'points="1.5,2.75 8.25,1.75"',
                           'stroke-width="0.01575"')
  end

  it "starts a new subpath per disjoint pair and respects style changes" do
    svg = convert(<<~CGM)
      LINECOLR 10 20 30; LINETYPE 3; LINE 0 0 5 5;
      LINETYPE 1; LINECOLR 0 0 255; DISJTLINE 0 0 10 10 20 0 30 10;
    CGM
    expect(svg.lines[1]).to include('stroke="#0a141e"', "stroke-dasharray=")
    expect(svg.lines[2]).to eq(<<~SVG)
      <path d="M0,50 10,40 M20,50 30,40" fill="none" stroke="#0000ff" stroke-width="0.1"/>
    SVG
  end

  it "keeps polygon fill and edges independent of line attributes" do
    svg = convert(<<~CGM, descriptors: "EDGEWIDTHMODE ABS;")
      LINECOLR 255 0 0; LINETYPE 3; INTSTYLE SOLID; FILLCOLR 0 255 0;
      EDGEVIS ON; EDGETYPE 4; EDGEWIDTH 2; EDGECOLR 0 0 255;
      POLYGON 0 0 50 50 100 0;
      EDGEVIS OFF; POLYGON 0 0 10 10 20 0;
    CGM
    expect(svg.lines[1]).to include('<polygon points="0,50 50,0 100,50"',
                                    'fill="#00ff00"', 'stroke="#0000ff"',
                                    'stroke-width="2"',
                                    'stroke-dasharray="8 4 2 4"')
    expect(svg.lines[2]).to include('fill="#00ff00"', 'stroke="none"')
  end

  it "draws hollow boundaries in the fill colour and leaves empty areas bare" do
    svg = convert(<<~CGM)
      FILLCOLR 0 10 0; POLYGON 0 0 1 1 2 0;
      INTSTYLE EMPTY; EDGEVIS ON; POLYGON 0 0 1 1 2 0;
    CGM
    expect(svg.lines[1]).to include('fill="none" stroke="#000a00"')
    expect(svg.lines[2]).to include('fill="none"', 'stroke="#000000"')
  end

  it "fills contours together and joins visible runs across the closing edge" do
    svg = convert(<<~CGM)
      INTSTYLE SOLID; FILLCOLR 255 0 0; EDGEVIS ON; EDGECOLR 0 0 255;
      POLYGONSET 0 0 VIS 100 0 INVIS 100 50 VIS 0 50 CLOSEVIS
                 10 10 VIS 20 10 INVIS 10 20 CLOSEINVIS;
    CGM
    expect(svg.lines[1]).to include(
      'd="M0,50 100,50 100,0 0,0 Z M10,40 20,40 10,30 Z"',
      'fill="#ff0000" fill-rule="evenodd"', 'stroke="none"'
    )
    expect(svg.lines[2]).to include('d="M100,0 0,0 0,50 100,50 M10,40 20,40"',
                                    'fill="none" stroke="#0000ff"')
  end

  it "honours global edge visibility and implicit final closure" do
    svg = convert(<<~CGM)
      INTSTYLE SOLID; POLYGONSET 0 0 VIS 1 1 VIS 2 0 VIS;
      EDGEVIS ON; POLYGONSET 0 0 INVIS 1 1 INVIS 2 0 CLOSEINVIS;
    CGM
    expect(svg.scan("<path").size).to eq(2)
    expect(svg.scan('stroke="none"').size).to eq(2)
  end

  it "round trips both binary lists at the active VDC precision" do
    builder = CgmBuilder.new.begin_metafile("m").begin_picture("p")
    builder.vdc_extent(0, 0, 100, 50).begin_picture_body
    builder.vdc_integer_precision(8)
    builder.element(4, 2, [1, 2, 3, 4].pack("c*"))
    builder.element(4, 8, [1, 2, 1, 3, 4, 0, 5, 6, 3].pack("ccn" * 3))
    document = Eikogram::Cgm.parse(builder.end_picture.end_metafile.octets)
    expect(document.to_svg.svg).to include('d="M1,48 3,46"',
                                           'd="M1,48 3,46 5,44 Z"')
    expect(Eikogram::Cgm.parse_cleartext(document.to_cleartext).to_binary)
      .to eq(builder.octets)
  end

  it "normalizes direct colours and millimetre widths to the picture scale" do
    result = Eikogram::Cgm.parse_cleartext(<<~CGM).to_svg
      BEGMF 'm'; COLRPREC 16; BEGPIC 'p'; COLRMODE DIRECT;
      SCALEMODE METRIC 0.5; LINEWIDTHMODE MILLIMETRE; BEGPICBODY;
      LINECOLR 65535 32768 0; LINEWIDTH 1.5; LINE 1 1 2 2; ENDPIC; ENDMF;
    CGM
    expect(result.svg).to include('stroke="#ff8000" stroke-width="3"')
    expect(result.losses).to be_empty
  end

  [63, 127, 255, 1000, 1023, 4095, 65_535].each do |maximum|
    it "renders full red at the declared COLRPREC maximum of #{maximum}" do
      result = Eikogram::Cgm.parse_cleartext(<<~CGM).to_svg
        BEGMF 'm'; COLRPREC #{maximum}; BEGPIC 'p'; VDCEXT 0 0 100 50;
        COLRMODE DIRECT; BEGPICBODY; LINECOLR #{maximum} 0 0;
        LINE 0 0 1 1; ENDPIC; ENDMF;
      CGM
      expect(result.svg).to include('stroke="#ff0000"')
      expect(result.losses).to be_empty
    end
  end

  it "preserves the fill and edge colour range through clear text" do
    document = Eikogram::Cgm.parse_cleartext(<<~CGM)
      BEGMF 'm'; COLRPREC 16#FFF; BEGPIC 'p'; COLRMODE DIRECT; BEGPICBODY;
      INTSTYLE SOLID; FILLCOLR 0 2048 4095; EDGEVIS ON; EDGECOLR 1024 0 0;
      POLYGON 0 0 10 0 10 10; ENDPIC; ENDMF;
    CGM
    reparsed = Eikogram::Cgm.parse_cleartext(document.to_cleartext)
    expect(reparsed.to_svg.svg).to include('fill="#0080ff"', 'stroke="#400000"')
    expect(reparsed.to_svg).to eq(document.to_svg)
  end

  it "measures fractional widths against the horizontal viewport dimension" do
    svg = convert("EDGEVIS ON; EDGEWIDTH 0.125; INTSTYLE SOLID;" \
                  "POLYGONSET 0 0 VIS 8 0 VIS 0 8 VIS;",
                  descriptors: "EDGEWIDTHMODE FRACTIONAL;", extent: "0 0 8 16")
    expect(svg.lines[2]).to include('d="M0,16 8,16 0,8 Z"', 'stroke-width="1"')
  end
end
