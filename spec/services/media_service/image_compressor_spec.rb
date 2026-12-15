require "rails_helper"

RSpec.describe MediaService::ImageCompressor do
  let(:input_path) { "/tmp/input_image.png" }
  let(:output_path) { "/tmp/output_image.png" }

  describe "#compress" do
    it "raises Error if input file is missing" do
      allow(File).to receive(:exist?).with(input_path).and_return(false)

      expect do
        described_class.compress(input_path)
      end.to raise_error(MediaService::Error, /Input file not found/)
    end

    it "raises Error if input file is empty" do
      allow(File).to receive(:exist?).with(input_path).and_return(true)
      allow(File).to receive(:zero?).with(input_path).and_return(true)

      expect do
        described_class.compress(input_path)
      end.to raise_error(MediaService::Error, /Input file is empty/)
    end

    it "loads image via Vips, resizes if larger than 1080p, and saves compressed" do
      allow(File).to receive(:exist?).with(input_path).and_return(true)
      allow(File).to receive(:zero?).with(input_path).and_return(false)
      allow(File).to receive(:size).with(input_path).and_return(50_000)

      allow(File).to receive(:exist?).with(output_path).and_return(true)
      allow(File).to receive(:zero?).with(output_path).and_return(false)
      allow(File).to receive(:size).with(output_path).and_return(20_000)

      vips_image = double("Vips::Image", width: 3840, height: 2160)
      resized_image = double("Vips::Image", width: 1920, height: 1080)

      allow(Vips::Image).to receive(:new_from_file).with(input_path).and_return(vips_image)
      allow(vips_image).to receive(:autorot).and_return(vips_image)
      allow(vips_image).to receive(:resize).with(0.5).and_return(resized_image)
      allow(resized_image).to receive(:pngsave).with(
        output_path,
        palette: true,
        Q: MediaConstants.image_png_quality,
        compression: MediaConstants.image_png_compression,
        strip: true
      )

      result = described_class.compress(input_path, output_path: output_path)

      expect(result).to eq(output_path)
      expect(vips_image).to have_received(:autorot)
      expect(resized_image).to have_received(:pngsave).with(
        output_path,
        palette: true,
        Q: MediaConstants.image_png_quality,
        compression: MediaConstants.image_png_compression,
        strip: true
      )
    end

    it "copies original file if compressed size is larger than or equal to original size" do
      allow(File).to receive(:exist?).with(input_path).and_return(true)
      allow(File).to receive(:zero?).with(input_path).and_return(false)
      allow(File).to receive(:size).with(input_path).and_return(20_000)

      allow(File).to receive(:exist?).with(output_path).and_return(true)
      allow(File).to receive(:zero?).with(output_path).and_return(false)
      allow(File).to receive(:size).with(output_path).and_return(25_000)

      allow(FileUtils).to receive(:cp).with(input_path, output_path)

      vips_image = double("Vips::Image", width: 800, height: 600)
      allow(Vips::Image).to receive(:new_from_file).with(input_path).and_return(vips_image)
      allow(vips_image).to receive(:autorot).and_return(vips_image)
      allow(vips_image).to receive(:pngsave).with(
        output_path,
        palette: true,
        Q: MediaConstants.image_png_quality,
        compression: MediaConstants.image_png_compression,
        strip: true
      )

      result = described_class.compress(input_path, output_path: output_path)

      expect(result).to eq(output_path)
      expect(FileUtils).to have_received(:cp).with(input_path, output_path)
    end

    it "raises Error when Vips encounters an error" do
      allow(File).to receive(:exist?).with(input_path).and_return(true)
      allow(File).to receive(:zero?).with(input_path).and_return(false)
      allow(Vips::Image).to receive(:new_from_file).with(input_path).and_raise(Vips::Error, "Unsupported file format")

      expect do
        described_class.compress(input_path, output_path: output_path)
      end.to raise_error(MediaService::Error, /Image compression failed: Unsupported file format/)
    end

    it "bakes EXIF orientation into pixels before stripping metadata on JPEG compression" do
      Dir.mktmpdir do |dir|
        rotated_jpeg = File.join(dir, "portrait.jpg")
        compressed_jpeg = File.join(dir, "portrait_compressed.jpg")

        base = Vips::Image.gaussnoise(600, 300).cast(:uchar)
        oriented = base.mutate { |img| img.set_type!(GObject.g_type_from_name("gint"), "orientation", 6) }
        oriented.jpegsave(rotated_jpeg, Q: 99)

        result = described_class.compress(rotated_jpeg, output_path: compressed_jpeg)
        reloaded = Vips::Image.new_from_file(result)

        expect(File.size(result)).to be < File.size(rotated_jpeg)
        expect(reloaded.width).to eq(300)
        expect(reloaded.height).to eq(600)
      end
    end
  end
end
