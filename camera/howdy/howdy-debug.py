#!/usr/bin/env python3
# Per-frame Howdy diagnostics for the IR camera: darkness, faces found, match distance.
# Usage: python3 howdy-debug.py [user] [exposure gain]   (distance < 0.35 = match)
import sys, json, configparser, time, glob, getpass
sys.path.insert(0, sorted(glob.glob('/usr/lib/python3*/site-packages/howdy'))[-1])
import cv2, dlib, numpy as np
import paths_factory
from recorders.video_capture import VideoCapture
user = sys.argv[1] if len(sys.argv) > 1 else getpass.getuser()
enc = []
for m in json.load(open(paths_factory.user_model_path(user))): enc += m["data"]
enc = np.array(enc)
cfg = configparser.ConfigParser(); cfg.read(paths_factory.config_file_path())
if len(sys.argv) > 3:  # optional: exposure gain overrides
    cfg.set("video", "camss_exposure", sys.argv[2]); cfg.set("video", "camss_gain", sys.argv[3])
det = dlib.get_frontal_face_detector()
pose = dlib.shape_predictor(paths_factory.shape_predictor_5_face_landmarks_path())
fenc = dlib.face_recognition_model_v1(paths_factory.dlib_face_recognition_resnet_model_v1_path())
vc = VideoCapture(cfg)
clahe = cv2.createCLAHE(clipLimit=2.0, tileGridSize=(8, 8))
sf = 320 / 368
for i in range(40):
    frame, gs = vc.read_frame(); gs = clahe.apply(gs)
    h = cv2.calcHist([gs], [0], None, [8], [0, 256]); dk = float(h[0][0] / h.sum() * 100)
    frame = cv2.resize(frame, None, fx=sf, fy=sf, interpolation=cv2.INTER_AREA)
    gs = cv2.resize(gs, None, fx=sf, fy=sf, interpolation=cv2.INTER_AREA)
    faces = det(gs, 1); d = []
    for fl in faces:
        lm = pose(frame, fl)
        e = np.array(fenc.compute_face_descriptor(frame, lm, 1))
        d.append(round(float(np.min(np.linalg.norm(enc - e, axis=1))), 3))
    print(f"{i:2d} dark={dk:5.1f} faces={len(faces)} dist={d}")
    if i == 20: cv2.imwrite('howdy-frame.png', gs)
vc.release()
print("models:", len(enc), "certainty threshold:", cfg.getfloat("video", "certainty", fallback=3.5) / 10)
