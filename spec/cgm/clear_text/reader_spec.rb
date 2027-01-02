# frozen_string_literal: true

require "spec_helper"

RSpec.describe "Eikogram::Cgm", ".parse_cleartext" do
  let(:source) do
    <<~CGM
      beg_mf "twins"/ MFVERSION +1;
      MFDESC 'A''s drawing'; % the picture starts here %
      BEGPIC 'p'; COLRMODE direct;
      VDCEXT (-10,0) (20,30); BEGPICBODY;
      CLIPRECT -5 0 10 15; CLIP ON;
      LINECOLR 16#ff,0,2#11; LINEWIDTH .125E+1;
      LINE (-1,+2),3 4; TEXT (5,6) FINAL "a""b";
      ESCAPE -16#2A, 'A''s %;/ data'/
      ENDPIC; ENDMF;
    CGM
  end

  let(:binary) do
    builder = CgmBuilder.new
    builder.begin_metafile("twins")
    builder.metafile_version(1)
    builder.metafile_description("A's drawing")
    builder.begin_picture("p")
    builder.colour_selection_mode(:direct)
    builder.vdc_extent(-10, 0, 20, 30)
    builder.begin_picture_body
    builder.clip_rectangle(-5, 0, 10, 15)
    builder.clip_indicator(true)
    builder.line_colour(255, 0, 3)
    builder.line_width(1.25)
    builder.polyline([[-1, 2], [3, 4]])
    builder.text(5, 6, 'a"b')
    builder.element(6, 1, builder.encode_integer(-42) +
                          builder.encode_string("A's %;/ data"))
    builder.end_picture
    builder.end_metafile
    Eikogram::Cgm.parse(builder.octets)
  end

  it "matches the binary elements from the delimiters through class 6" do
    document = Eikogram::Cgm.parse_cleartext(source)
    expect(document).to be_valid
    expect(document.elements.map(&:name)).to eq(binary.elements.map(&:name))
    expect(document.elements.map(&:parameters))
      .to eq(binary.elements.map(&:parameters))
    expect(document.to_binary).to eq(binary.to_binary)
  end

  it "reads the canonical clear text of the binary twin" do
    expect(binary.to_cleartext).to include("ESCAPE -42 'A''s %;/ data';")
    expect(Eikogram::Cgm.parse_cleartext(binary.to_cleartext).to_binary)
      .to eq(binary.to_binary)
  end

  it "uses the current integer precision for escape identifiers" do
    text = "INTEGERPREC 8; ESCAPE -128 ''; ESCAPE 127 '#{'x' * 255}';"
    elements = Eikogram::Cgm.parse_cleartext(text).elements
    expect(elements[1].octets).to eq("\x80\x00".b)
    expect(elements[2].octets).to eq("\x7f\xff\x00\xff".b + ("x" * 255))
  end

  it "rejects a truncated escape data record when producing clear text" do
    builder = CgmBuilder.new
    builder.element(6, 1, "\x00\x01\x02x".b)
    builder.end_metafile
    expect { Eikogram::Cgm.parse(builder.octets).to_cleartext }
      .to raise_error(Eikogram::Cgm::ClearTextError) { |error|
        expect(error.code).to eq(:malformed_binary_parameters)
      }
  end

  it "accepts a radix point without fractional digits in real coordinates" do
    text = "VDCTYPE REAL; LINE (2.,-3.e1) (.5,0);"
    points = Eikogram::Cgm.parse_cleartext(text).elements.last.parameters.points
    expect(points.map(&:to_h)).to eq([{ x: 2, y: -30 }, { x: 0.5, y: 0 }])
  end

  it "accumulates signed deltas from the first point of an incremental line" do
    text = "VDCTYPE 0; INCRLINE (1,2) (-3,+4) (1,-1);"
    points = Eikogram::Cgm.parse_cleartext(text).elements.last.parameters.points
    expect(points.map(&:to_h))
      .to eq([{ x: 1, y: 2 }, { x: -2, y: 6 }, { x: -1, y: 5 }])
  end

  it "reads paired disjoint segments in absolute and incremental form" do
    text = "DISJTLINE (1,2) (3,4) (5,6) (7,8); " \
           "INCRDISJTLINE 1 2 2 2 2 2 2 2;"
    elements = Eikogram::Cgm.parse_cleartext(text).elements
    endpoints = [1, 2, 3, 4, 5, 6, 7, 8].pack("n*")
    expect(elements.map(&:octets)).to eq([endpoints, endpoints])
  end

  [
    ["ESCAPE;", :missing_parameter, 0],
    ["ESCAPE 1;", :missing_parameter, 0],
    ["ESCAPE 'data';", :wrong_parameters, 7],
    ["ESCAPE 1 2;", :wrong_parameters, 9],
    ["ESCAPE 1 'a' 'b';", :too_many_parameters, 13],
    ["ESCAPE 32768 '';", :value_out_of_range, 7],
    ["ESCAPE 2#2 '';", :invalid_number, 7],
    ["ESCAPE ,1 'a';", :omitted_parameter, 7],
    ["LINE;", :missing_parameter, 0],
    ["LINE (1-2);", :invalid_number, 6],
    ["LINE (16#A+2);", :invalid_number, 6],
    ["LINE (,1,2);", :omitted_parameter, 6],
    ["LINE (1,2,);", :omitted_parameter, 10],
    ["DISJTLINE (1,2);", :wrong_parameters, 10],
    ["INCRDISJTLINE 1 2 3 4 (5,6);", :wrong_parameters, 22],
    ["CLIP 2;", :unknown_enum_value, 5],
    ["ENDPIC; UNKNOWN 1;", :unknown_element, 8],
  ].each do |text, code, offset|
    it "reports #{code} for #{text.inspect} at byte #{offset}" do
      expect { Eikogram::Cgm.parse_cleartext(text) }
        .to raise_error(Eikogram::Cgm::ClearTextError) { |error|
          expect(error).to have_attributes(code: code, offset: offset)
        }
    end
  end
end
