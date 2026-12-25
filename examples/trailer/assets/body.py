"""A generic person to dress and pose: the MakeHuman project's base mesh and skeleton (CC0), read from a folder of base.obj,
default.mhskel and default_weights.mhw. Metres, z up, facing -y, feet near 0."""
import json
import numpy as np


def rotation(axis, degrees):
    a = np.radians(degrees); x, y, z = np.asarray(axis, float) / np.linalg.norm(axis); c, s = np.cos(a), np.sin(a); t = 1 - c
    return np.array([[t * x * x + c, t * x * y - s * z, t * x * z + s * y], [t * x * y + s * z, t * y * y + c, t * y * z - s * x], [t * x * z - s * y, t * y * z + s * x, t * z * z + c]])


# A man of no one's looks: a mean of the project's three, somewhat strong.
MAN = {'caucasian-male-young': 0.34, 'asian-male-young': 0.33, 'african-male-young': 0.33, 'universal-male-young-maxmuscle-averageweight': 0.45}


class Body:
    def __init__(self, folder, targets={}):
        """`targets` names shapes of the same project, NAME.target, and how much of each to add."""
        points, groups, name = [], {}, ''
        for line in open(f'{folder}/base.obj'):
            t = line.split()
            if not t: continue
            if t[0] == 'v': points.append([float(v) for v in t[1:4]])
            elif t[0] == 'g': name = t[1]
            elif t[0] == 'f': groups.setdefault(name, []).append([int(v.split('/')[0]) - 1 for v in t[1:]])
        p = np.array(points) * 0.1
        for name, share in targets.items():
            t = np.array([line.split() for line in open(f'{folder}/{name}.target') if line[0] not in '#\n'], float); p[t[:, 0].astype(int)] += 0.1 * share * t[:, 1:]
        # Decimetres, y up, facing z, as they come.
        self.points = np.stack([p[:, 0], -p[:, 2], p[:, 1]], -1); self.points[:, 2] -= self.points[:13380, 2].min(); self.groups = groups
        rig = json.load(open(f'{folder}/default.mhskel')); joints = rig['joints']; at = lambda j: self.points[joints[j]].mean(0)
        self.bones = {k: (at(b['head']), at(b['tail']), b['parent']) for k, b in rig['bones'].items()}
        self.weights = {k: (np.array([i for i, _ in w], int), np.array([x for _, x in w])) for k, w in json.load(open(f'{folder}/default_weights.mhw'))['weights'].items()}

    def order(self):
        done = []
        while len(done) < len(self.bones):
            done += [k for k, b in self.bones.items() if k not in done and (b[2] is None or b[2] in done)]
        return done

    def frames(self, pose, share=1.0):
        """Each bone's 3x4 move, `share` of the way into `pose`: {bone: the way it is to point, or [(axis, degrees), ...] to
        turn about the body's own axes}."""
        full, out = {}, {}
        for k in self.order():
            head, tail, parent = self.bones[k]; r = np.eye(3); want = pose.get(k, ())
            if isinstance(want, tuple) and len(want) == 3:
                was = (tail - head) / np.linalg.norm(tail - head); to = (full[parent] if parent else np.eye(3)).T @ (np.array(want, float) / np.linalg.norm(want))
                axis = np.cross(was, to); size = np.linalg.norm(axis)
                turns = [(axis, np.degrees(np.arctan2(size, was @ to)))] if size > 1e-6 else []
            else: turns = want
            for axis, degrees in turns: r = rotation(axis, degrees) @ r
            full[k] = (full[parent] if parent else np.eye(3)) @ r
            r = np.eye(3)
            for axis, degrees in turns: r = rotation(axis, degrees * share) @ r
            up = out[parent] if parent else np.eye(3, 4)
            out[k] = np.concatenate([up[:, :3] @ r, (up[:, :3] @ (head - r @ head) + up[:, 3])[:, None]], 1)
        return out

    def moves(self, pose, share=1.0):
        """Each point's own 3x4 move."""
        frames = self.frames(pose, share); sum_ = np.zeros((len(self.points), 3, 4)); total = np.zeros(len(self.points))
        for k, (i, w) in self.weights.items():
            np.add.at(sum_, i, w[:, None, None] * frames[k]); np.add.at(total, i, w)
        bare = total == 0; sum_[bare] = np.eye(3, 4); total[bare] = 1; return sum_ / total[:, None, None]

    def posed(self, pose, share=1.0):
        m = self.moves(pose, share); return np.einsum('nij,nj->ni', m[:, :, :3], self.points) + m[:, :, 3]

    def joint(self, bone, pose, tail=False, share=1.0):
        m = self.frames(pose, share)[bone]; return m[:, :3] @ self.bones[bone][1 if tail else 0] + m[:, 3]

    def fist(self, side, pose, curl, thumb=30):
        """`pose` with the fingers of hand `side` closed by `curl` degrees a joint."""
        a, b = self.bones[f'finger2-1.{side}'], self.bones[f'finger5-1.{side}']; way = a[1] - a[0]
        across = b[0] - a[0]; out = dict(pose)
        # Fingers bend about the line across the knuckles, towards the palm: down and in, as the arms hang at rest.
        sign = 1 if side == 'L' else -1
        for f in (2, 3, 4, 5):
            for j in (1, 2, 3): out[f'finger{f}-{j}.{side}'] = [(across, sign * curl * (1.1 if j == 2 else 0.9))]
        out[f'finger1-2.{side}'] = [(np.cross(across, way), -thumb * 0.4), (across, sign * thumb * 0.5)]
        out[f'finger1-3.{side}'] = [(across, sign * thumb)]
        return out

    def main_bone(self):
        """The bone that moves each point most."""
        best = np.zeros(len(self.points)); out = np.full(len(self.points), '', object)
        for k, (i, w) in self.weights.items():
            more = w > best[i]; best[i[more]] = w[more]; out[i[more]] = k
        return out
