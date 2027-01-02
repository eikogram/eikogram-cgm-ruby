# frozen_string_literal: true

require "spec_helper"

RSpec.describe Eikogram::Cgm::WebCGM do
  def report_for(octets)
    described_class.validate(Eikogram::Cgm.parse(octets))
  end

  def missing?(report, codes)
    codes.all? { |code| report.has_code?(code) }
  end

  def has_code?(octets, code)
    report_for(octets).has_code?(code)
  end

  describe "a conforming WebCGM 2.1 metafile" do
    it "has no diagnostics" do
      report = report_for(WebCGMFixtures.valid)
      expect(report).to be_valid
      expect(report).to be_empty
      expect(report.to_s).to eq("WebCGM 2.1 profile: no diagnostics")
    end

    it "exposes the report API on a diagnostic" do
      report = report_for(WebCGMFixtures.minimal)
      diagnostic = report.diagnostics.first
      expect(diagnostic.code).to eq(:missing_metafile_version)
      expect(diagnostic.severity).to eq(:error)
      expect(diagnostic.offset).to eq(0)
      expect(diagnostic.message).to include("METAFILE VERSION")
    end
  end

  describe "the encoding rule" do
    it "rejects a clear-text document with only the encoding diagnostic" do
      binary = Eikogram::Cgm.parse(WebCGMFixtures.valid)
      clear = Eikogram::Cgm.parse_cleartext(binary.to_cleartext)
      report = described_class.validate(clear)
      expect(report.has_code?(:non_binary_encoding)).to be(true)
      expect(report.diagnostics.map(&:code).uniq).to eq([:non_binary_encoding])
      expect(report).not_to be_valid
    end
  end

  describe "required elements" do
    it "reports every missing required descriptor and delimiter" do
      report = report_for(WebCGMFixtures.minimal)
      required = %i[
        missing_metafile_version missing_metafile_description
        missing_metafile_element_list missing_character_coding_announcer
        missing_scaling_mode missing_begin_picture
        missing_begin_picture_body missing_end_picture
      ]
      expect(missing?(report, required)).to be(true)
    end

    it "reports a missing BEGIN METAFILE" do
      expect(has_code?(WebCGMFixtures.no_begin,
                       :missing_begin_metafile)).to be(true)
    end
  end

  describe "metafile description keywords" do
    it "matches whole profile keywords, including quoted mixed-case values" do
      description = '"ProfileId:WebCGM" "ProfileEd:2.1" "ColourClass:Colour"'
      builder = WebCGMFixtures.prefix(description: description)
      expect(report_for(WebCGMFixtures.finish(builder))).to be_valid
    end

    it "rejects partial matches for profile, edition and colour class" do
      description = "ProfileId:WebCGMExtra ProfileEd:2.10 ColourClass:colourful"
      builder = WebCGMFixtures.prefix(description: description)
      report = report_for(WebCGMFixtures.finish(builder))
      expect(report.diagnostics.map(&:code)).to contain_exactly(
        :missing_profile_id, :missing_profile_edition, :missing_colour_class
      )
    end

    it "requires ProfileId, ProfileEd and ColourClass" do
      report = report_for(WebCGMFixtures.bad_keywords)
      required = %i[missing_profile_id missing_profile_edition
                    missing_colour_class]
      expect(missing?(report, required)).to be(true)
    end
  end

  describe "version restrictions" do
    it "rejects malformed version and description parameters" do
      builder = CgmBuilder.new
      builder.begin_metafile("test")
      builder.element(1, 1, "")
      builder.element(1, 2, "\x7f")
      builder.end_metafile
      report = report_for(builder.octets)
      expect(report.diagnostics.map(&:code)).to include(
        :unsupported_metafile_version, :missing_profile_id
      )
    end

    def descriptor_report(id, version)
      builder = WebCGMFixtures.build_prefix(CgmBuilder.new,
                                            version: version) do |mf|
        mf.element(1, id, id == 19 ? mf.encode_index(1) : "")
      end
      report_for(WebCGMFixtures.finish(builder))
    end

    it "accepts metafile versions 1 to 4" do
      expect(has_code?(WebCGMFixtures.unsupported_version,
                       :unsupported_metafile_version)).to be(true)
    end

    it "requires a metafile version high enough for an element" do
      expect(has_code?(WebCGMFixtures.version_required,
                       :element_requires_version)).to be(true)
    end

    [
      [18, "SEGMENT PRIORITY EXTENT", 2],
      [19, "COLOUR MODEL", 3],
      [20, "COLOUR CALIBRATION", 3],
      [21, "FONT PROPERTIES", 3],
      [22, "GLYPH MAPPING", 3],
      [23, "SYMBOL LIBRARY LIST", 3],
      [24, "PICTURE DIRECTORY", 4],
    ].each do |id, name, minimum|
      (1...minimum).each do |version|
        it "reports the version requirement for #{name} in v#{version}" do
          report = descriptor_report(id, version)
          message = "#{name} requires metafile version #{minimum}, " \
                    "but the metafile declares version #{version}"
          expect(report.diagnostics).to include(
            have_attributes(code: :element_requires_version, message: message),
          )
          expect(report).not_to be_valid
        end
      end

      it "raises no version error for #{name} at version #{minimum}" do
        report = descriptor_report(id, minimum)
        expect(report.has_code?(:element_requires_version)).to be(false)
      end
    end
  end

  describe "prohibited elements" do
    {
      18 => "SEGMENT PRIORITY EXTENT",
      20 => "COLOUR CALIBRATION",
      22 => "GLYPH MAPPING",
    }.each do |id, name|
      it "rejects #{name} as a prohibited metafile descriptor" do
        builder = WebCGMFixtures.build_prefix(CgmBuilder.new,
                                              version: 3) do |mf|
          mf.element(1, id, "")
        end
        report = report_for(WebCGMFixtures.finish(builder))

        expect(report).not_to be_valid
        expect(report.diagnostics).to contain_exactly(
          have_attributes(code: :prohibited_element, message: include(name)),
        )
      end
    end

    it "counts each prohibited element and requires text lists" do
      report = report_for(WebCGMFixtures.prohibited_elements)
      prohibited = report.diagnostics
      prohibited = prohibited.select { |d| d.code == :prohibited_element }
      expect(prohibited.size).to eq(5)
      expect(report.has_code?(:missing_font_list)).to be(true)
      expect(report.has_code?(:missing_character_set_list)).to be(true)
    end
  end

  describe "picture structure" do
    it "still reports a duplicate body in the same picture" do
      builder = WebCGMFixtures.prefix
      builder.begin_picture_body
      report = report_for(WebCGMFixtures.finish(builder))
      expect(report.diagnostics.map(&:code)).to eq([:duplicate_element])
    end

    it "permits exactly one picture per metafile" do
      expect(has_code?(WebCGMFixtures.two_pictures,
                       :multiple_pictures)).to be(true)
    end

    it "requires graphical primitives to appear inside the picture body" do
      expect(has_code?(WebCGMFixtures.primitive_outside_picture,
                       :picture_structure)).to be(true)
    end
  end

  describe "scaling mode and character coding" do
    it "requires metric scaling and the basic 8-bit announcer" do
      report = report_for(WebCGMFixtures.bad_scaling_and_coding)
      expect(report.has_code?(:invalid_scaling_mode)).to be(true)
      expect(report.has_code?(:invalid_character_coding_announcer))
        .to be(true)
    end
  end

  describe "VDC extents and clip rectangles" do
    it "rejects a zero-area VDC extent" do
      expect(has_code?(WebCGMFixtures.zero_width_extent,
                       :invalid_vdc_extent)).to be(true)
    end

    it "rejects a zero-area clip rectangle" do
      expect(has_code?(WebCGMFixtures.zero_height_clip,
                       :invalid_clip_rectangle)).to be(true)
    end
  end

  describe "precision values" do
    it "restricts both colour and colour index precision to 8 or 16 bits" do
      builder = WebCGMFixtures.prefix
      builder.colour_precision(24)
      builder.element(1, 8, builder.encode_integer(32))
      report = report_for(WebCGMFixtures.finish(builder))
      expect(report.diagnostics.map(&:code)).to eq([:invalid_precision] * 2)
    end

    it "restricts INTEGER PRECISION to 16 or 32" do
      expect(has_code?(WebCGMFixtures.bad_integer_precision,
                       :invalid_precision)).to be(true)
    end
  end

  describe "colour models" do
    [1, 6, 7, 8].each do |model|
      it "accepts colour model #{model}" do
        builder = WebCGMFixtures.build_prefix(CgmBuilder.new,
                                              version: 3) do |mf|
          mf.element(1, 19, mf.encode_index(model))
        end
        expect(report_for(WebCGMFixtures.finish(builder))).to be_valid
      end
    end

    it "reports an unsupported model at the colour model descriptor" do
      builder = WebCGMFixtures.prefix(version: 3)
      offset = builder.octets.bytesize
      builder.element(1, 19, builder.encode_index(2))
      report = Eikogram::Cgm.validate(WebCGMFixtures.finish(builder))
      expect(report.diagnostics.first.requirement_id)
        .to eq("webcgm.invalid_colour_model")
      expect(report.diagnostics.first.location.byte_offset).to eq(offset)
    end
  end

  describe "interior styles" do
    it "prohibits the geometric pattern interior style" do
      expect(has_code?(WebCGMFixtures.geometric_pattern,
                       :prohibited_interior_style)).to be(true)
    end
  end

  describe "graphical text" do
    it "checks font indices against the one-based font list" do
      builder = WebCGMFixtures.prefix
      builder.font_list("Helvetica")
      offsets = {}
      [0, 1, 2].each do |index|
        offsets[index] = builder.octets.bytesize
        builder.element(5, 10, builder.encode_index(index))
      end
      report = Eikogram::Cgm.validate(WebCGMFixtures.finish(builder))
      expect(report.diagnostics.map(&:requirement_id))
        .to eq(["webcgm.invalid_font_index"] * 2)
      expect(report.diagnostics.map { |d| d.location.byte_offset })
        .to eq([offsets[0], offsets[2]])
    end

    it "does not accept an empty font list for graphical text" do
      builder = WebCGMFixtures.prefix
      builder.font_list
      builder.element(4, 6, WebCGMFixtures.append_text_payload(builder))
      expect(has_code?(WebCGMFixtures.finish(builder), :missing_font_list))
        .to be(true)
    end

    it "requires FONT LIST and CHARACTER SET LIST when text is present" do
      report = report_for(WebCGMFixtures.text_without_lists)
      expect(report.has_code?(:missing_font_list)).to be(true)
      expect(report.has_code?(:missing_character_set_list)).to be(true)
    end

    it "accepts text when both lists are present" do
      expect(report_for(WebCGMFixtures.text_with_lists)).to be_valid
    end
  end

  describe "a truncated metafile" do
    it "reports MissingEndMetafile" do
      expect(has_code?(WebCGMFixtures.truncated_end,
                       :missing_end_metafile)).to be(true)
    end
  end

  describe "the diagnostic code vocabulary" do
    it "exposes the codes and accepts symbols or strings" do
      report = report_for(WebCGMFixtures.minimal)
      expect(report.has_code?("MissingMetafileVersion")).to be(true)
      expect(described_class::DiagnosticCode::ALL)
        .to include(:missing_metafile_version)
    end
  end
end
