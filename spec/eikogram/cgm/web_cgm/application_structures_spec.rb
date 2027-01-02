# frozen_string_literal: true

require "spec_helper"

RSpec.describe Eikogram::Cgm::WebCGM::ApplicationStructures do
  let(:builder) { WebCGMFixtures.prefix(version: 4) }
  let(:document) { Eikogram::Cgm.parse(WebCGMFixtures.finish(builder)) }
  let(:report) { Eikogram::Cgm.validate(document) }

  def begin_aps(id, type = "grobject", inheritance: 0)
    builder.element(0, 21, builder.encode_string(id) +
                           builder.encode_string(type) +
                           builder.encode_integer(inheritance))
  end

  def body
    builder.element(0, 22, "")
  end

  def end_aps
    builder.element(0, 23, "")
  end

  def attribute(name, *strings)
    record = [14, strings.size].pack("n2")
    strings.each { |value| record << builder.encode_string(value) }
    builder.element(9, 1, builder.encode_string(name) +
                          builder.encode_string(record))
  end

  def violation(message)
    have_attributes(requirement_id: "webcgm.invalid_application_structure",
                    message: include(message))
  end

  it "accepts a nested hotspot and preserves its binary representation" do
    begin_aps("parts", "layer")
    attribute("layername", "Parts")
    body
    begin_aps("button")
    attribute("linkuri", "manual.html", "Manual", "")
    body
    builder.rectangle(1, 1, 5, 5)
    end_aps
    end_aps
    expect(document).to be_valid
    expect(report.diagnostics).to be_empty
    expect(document.to_binary).to eq(builder.octets)
  end

  it "accepts controls and graphical attributes in a hotspot body" do
    begin_aps("button")
    attribute("linkuri", "manual.html", "Manual", "")
    body
    builder.clip_indicator(true)
    builder.line_type(1)
    end_aps
    expect(report.valid).to be(true)
    expect(report.diagnostics).to be_empty
  end

  it "rejects controls and graphical attributes in a hotspot header" do
    begin_aps("button")
    attribute("linkuri", "manual.html", "Manual", "")
    control = builder.octets.bytesize
    builder.clip_indicator(true)
    graphic_attribute = builder.octets.bytesize
    builder.line_type(1)
    body
    end_aps
    expect(report.valid).to be(false)
    expect(report.diagnostics).to all(violation("content before BEGIN"))
    expect(report.diagnostics.map { |d| d.location.byte_offset })
      .to eq([control, graphic_attribute])
  end

  it "locates a repeated identifier at the second begin element" do
    begin_aps("part")
    body
    offset = builder.octets.bytesize
    begin_aps("part")
    body
    end_aps
    end_aps
    expect(report.diagnostics).to contain_exactly(violation("duplicate APS"))
    expect(report.diagnostics.first.location.byte_offset).to eq(offset)
  end

  it "checks identifier, type and inheritance" do
    begin_aps("", "other", inheritance: 1)
    body
    end_aps
    expect(report.diagnostics).to contain_exactly(
      violation("missing APS identifier"), violation("unknown WebCGM APS type"),
      violation("inheritance")
    )
  end

  it "rejects an attribute after the body and an unclosed structure" do
    begin_aps("button")
    body
    attribute("linkuri", "manual.html", "Manual", "")
    expect(report.diagnostics).to contain_exactly(
      violation("outside an APS header"), violation("missing END")
    )
  end

  it "allows multiple links but only one screentip on a text hotspot" do
    begin_aps("paragraph", "para")
    body
    begin_aps("word", "subpara")
    attribute("linkuri", "one.html", "One", "")
    attribute("linkuri", "two.html", "Two", "")
    attribute("screentip", "First")
    attribute("screentip", "Second")
    body
    end_aps
    end_aps
    expect(report.diagnostics)
      .to contain_exactly(violation("duplicate screentip"))
  end

  it "rejects a structure outside the picture body" do
    builder.end_picture
    begin_aps("part")
    builder.end_metafile
    result = Eikogram::Cgm.validate(builder.octets)
    expect(result.diagnostics).to contain_exactly(violation("outside picture"))
  end

  it "rejects invalid delimiter sequences and graphics in the header" do
    end_aps
    body
    begin_aps("button")
    builder.rectangle(1, 1, 5, 5)
    end_aps
    expect(report.diagnostics).to contain_exactly(
      violation("unmatched END"), violation("unexpected BEGIN"),
      violation("content before"), violation("missing BEGIN")
    )
  end

  it "checks parent types and attributes for text hotspots" do
    begin_aps("part")
    attribute("layerdesc", "Parts")
    body
    begin_aps("word", "subpara")
    body
    end_aps
    end_aps
    expect(report.diagnostics).to contain_exactly(
      violation("attribute not permitted"), violation("invalid nesting")
    )
  end

  it "rejects unnamed layers and graphics outside the layers" do
    begin_aps("parts", "layer")
    body
    end_aps
    builder.rectangle(1, 1, 5, 5)
    expect(report.diagnostics).to contain_exactly(
      violation("layername"), violation("only layers")
    )
  end

  it "reports malformed structure parameters without raising" do
    builder.element(0, 21, builder.encode_string("part"))
    expect(report.diagnostics).to contain_exactly(violation("malformed"))
  end

  context "with a version 3 metafile" do
    let(:builder) { WebCGMFixtures.prefix(version: 3) }

    it "requires version 4 for each APS element" do
      begin_aps("button")
      attribute("name", "Button")
      body
      end_aps
      expect(report.diagnostics.map(&:requirement_id))
        .to eq(["webcgm.element_requires_version"] * 4)
    end
  end
end
