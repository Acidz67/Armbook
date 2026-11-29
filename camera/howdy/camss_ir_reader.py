# Howdy recorder for Qualcomm CAMSS raw IR sensors (e.g. Himax HM1092 on the
# ASUS Zenbook A14). The CAMSS RDI node only delivers MIPI-packed 10-bit
# greyscale (Y10P), which OpenCV/ffmpeg cannot read, so this reader:
#   1. routes the sensor to an RDI video node with media-ctl,
#   2. streams raw frames with v4l2-ctl to a pipe,
#   3. unpacks Y10P to 8-bit and hands Howdy BGR frames like cv2.VideoCapture.
#
# config.ini [video]:
#   recording_plugin = camss_ir
#   device_path = /dev/howdy-ir         (RDI video node, udev symlink)
#   camss_media = /dev/media0
#   camss_sensor = hm1092                (entity name or its prefix)
#   camss_csiphy = msm_csiphy0
#   camss_csid = msm_csid3
#   camss_rdi = msm_vfe1_rdi0
#   frame_width = 648, frame_height = 368
#   camss_exposure = 719, camss_gain = 0  (sensor controls, -1 = leave)
#   dark_threshold = 95  (IR strobe: lit frames are still ~80% dark pixels)

import glob
import os
import subprocess

import numpy
from cv2 import CAP_PROP_FRAME_HEIGHT, CAP_PROP_FRAME_WIDTH, COLOR_GRAY2BGR, cvtColor


def _run(args):
	subprocess.run(args, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=False)


class camss_ir_reader:
	def __init__(self, config):
		g = lambda k, d: config.get("video", k, fallback=d)
		self.device_path = g("device_path", "/dev/video3")
		self.media = g("camss_media", "/dev/media0")
		self.sensor = g("camss_sensor", "hm1092")
		self.csiphy = g("camss_csiphy", "msm_csiphy0")
		self.csid = g("camss_csid", "msm_csid3")
		self.rdi = g("camss_rdi", "msm_vfe1_rdi0")
		self.exposure = int(g("camss_exposure", "719"))
		self.gain = int(g("camss_gain", "0"))
		self.width = int(g("frame_width", "648"))
		self.height = int(g("frame_height", "368"))
		if self.width <= 0:
			self.width = 648
		if self.height <= 0:
			self.height = 368
		self.proc = None
		self.stride = 0

	# --- cv2.VideoCapture-like API -------------------------------------------------
	def set(self, prop, value):
		if prop == CAP_PROP_FRAME_WIDTH and value > 0:
			self.width = int(value)
		elif prop == CAP_PROP_FRAME_HEIGHT and value > 0:
			self.height = int(value)

	def get(self, prop):
		if prop == CAP_PROP_FRAME_WIDTH:
			return self.width
		if prop == CAP_PROP_FRAME_HEIGHT:
			return self.height
		return 0

	def grab(self):
		self._start()
		return True

	def read(self):
		self._start()
		size = self.stride * self.height
		buf = bytearray()
		while len(buf) < size:
			chunk = self.proc.stdout.read(size - len(buf))
			if not chunk:
				return False, None
			buf += chunk
		raw = numpy.frombuffer(bytes(buf), numpy.uint8).reshape(self.height, self.stride)
		packed = raw[:, : self.width * 5 // 4].reshape(self.height, -1, 5)
		gray = numpy.ascontiguousarray(packed[:, :, :4].reshape(self.height, self.width))
		return True, cvtColor(gray, COLOR_GRAY2BGR)

	def release(self):
		if self.proc is not None:
			self.proc.terminate()
			try:
				self.proc.wait(timeout=2)
			except subprocess.TimeoutExpired:
				self.proc.kill()
			self.proc = None

	def __del__(self):
		self.release()

	# --- internals -------------------------------------------------------------
	def _subdev(self):
		"""Find the sensor subdev; accept a name prefix ("hm1092") as well as
		the full entity name ("hm1092 6-0024"), whose bus number can vary."""
		for name in sorted(glob.glob("/sys/class/video4linux/v4l-subdev*/name")):
			with open(name) as f:
				ent = f.read().strip()
			if ent == self.sensor or ent.split(" ")[0] == self.sensor.split(" ")[0]:
				self.sensor = ent
				return "/dev/" + os.path.basename(os.path.dirname(name))
		return None

	def _setup(self):
		sd = self._subdev()
		m, w, h = self.media, self.width, self.height
		fmt = "[fmt:Y10_1X10/%dx%d field:none]" % (w, h)
		# a CSIPHY source can only feed one CSID: drop any other route first
		for csid in ("msm_csid0", "msm_csid3", "msm_csid4"):
			if csid != self.csid:
				_run(["media-ctl", "-d", m, "-l", '"%s":1->"%s":0[0]' % (self.csiphy, csid)])
		_run(["media-ctl", "-d", m, "-l", '"%s":1->"%s":0[1]' % (self.csiphy, self.csid)])
		_run(["media-ctl", "-d", m, "-l", '"%s":1->"%s":0[1]' % (self.csid, self.rdi)])
		for ent in (self.sensor, self.csiphy, self.csid, self.rdi):
			_run(["media-ctl", "-d", m, "-V", '"%s":0%s' % (ent, fmt)])
		_run(["v4l2-ctl", "-d", self.device_path,
		      "--set-fmt-video=width=%d,height=%d,pixelformat=Y10P" % (w, h)])
		if sd:
			ctrls = []
			if self.exposure >= 0:
				ctrls.append("exposure=%d" % self.exposure)
			if self.gain >= 0:
				ctrls.append("analogue_gain=%d" % self.gain)
			if ctrls:
				_run(["v4l2-ctl", "-d", sd, "-c", ",".join(ctrls)])
		out = subprocess.run(["v4l2-ctl", "-d", self.device_path, "--get-fmt-video"],
		                     capture_output=True, text=True).stdout
		self.stride = self.width * 5 // 4
		for line in out.splitlines():
			if "Bytes per Line" in line:
				self.stride = int(line.split(":")[1])

	def _start(self):
		if self.proc is not None:
			return
		self._setup()
		self.proc = subprocess.Popen(
			["v4l2-ctl", "-d", self.device_path, "--stream-mmap", "--stream-count=0",
			 "--stream-to=-"],
			stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, bufsize=0)
