"""The head's net as the tool has it, for scripts that look at people or fit them: the same steps as model.zig and surface.zig, in numpy."""
import numpy as np
from scipy import sparse
from scipy.spatial import cKDTree


class Head:
    """`file` is the model's gnm_head.npz. `numbers` are who somebody is and how he holds his face, 253 and 383."""

    def __init__(s, file):
        z = np.load(file, allow_pickle=False)
        s.rest = z["template_vertex_positions"].astype(float)
        s.basis = np.concatenate([z["vertex_identity_basis"], z["expression_basis"]]).astype(float)
        s.quads = z["quads"].astype(int)
        s.image = np.zeros((len(s.rest), 2))
        s.image[s.quads] = z["quad_uvs"]
        s.groups = dict(zip(z["vertex_group_names"], z["vertex_groups"]))
        s.joints = dict(zip(z["joint_names"], range(9)))
        s.joint_rest, s.joint_basis = z["template_joint_positions"].astype(float), z["joint_identity_basis"].astype(float)

    def points(s, numbers):
        return s.rest + np.tensordot(numbers, s.basis, 1)

    def eyes(s, numbers):
        """The middles of the left and the right eye."""
        j = s.joint_rest + np.tensordot(numbers[:253], s.joint_basis, 1)
        return j[[s.joints["left_eye"], s.joints["right_eye"]]]

    def part(s, *groups):
        """The quads that lie wholly in one of the groups."""
        inside = np.max([s.groups[g] > 0.5 for g in groups], 0)
        return s.quads[inside[s.quads].all(1)]


def ducts(head):
    """The quads between the eyeballs and the inner corners of the lids, where the flesh is bare: all from one point there up to the
    rims of the lids and to the eye."""
    rims = {566, 568, 572, 575, 633, 630, 4899, 4900, 4901, 4902, 4889, 621, 619, 618, 617, 1044}
    skin, stop = head.part("skin"), np.zeros(len(head.rest), bool)
    stop[head.part("eye_sockets")] = True
    stop[list(rims)] = True
    inside = np.arange(len(head.rest)) == 1174
    while True:
        q = skin[inside[skin].any(1)]
        more = inside.copy()
        more[q] = True
        more &= ~stop
        if (more == inside).all():
            break
        inside = more
    other = cKDTree(head.rest).query(head.rest * [-1, 1, 1])[1]
    return np.concatenate([q, other[q][:, ::-1]])


def finer(count, quads):
    """Surface.finer: every quad cut into four and the whole rounded. The matrix that makes the new points out of the old, and the new quads."""
    f = len(quads)
    sides = np.stack([quads, np.roll(quads, -1, 1)], 2).reshape(-1, 2)
    edges, which = np.unique(np.sort(sides, 1), axis=0, return_inverse=True)
    which = which.reshape(-1)
    m, face = len(edges), np.repeat(np.arange(f), 4)
    middles = sparse.csr_matrix((np.full(4 * f, 0.25), (face, quads.ravel())), (f, count))
    halves = sparse.csr_matrix((np.full(2 * m, 0.5), (np.repeat(np.arange(m), 2), edges.ravel())), (m, count))
    faces_of = sparse.csr_matrix((np.ones(4 * f), (which, face)), (m, f))
    shut = (np.bincount(which, minlength=m) == 2).astype(float)
    on_edges = sparse.diags(1 - 0.5 * shut) @ halves + sparse.diags(0.25 * shut) @ faces_of @ middles
    faces_at = sparse.csr_matrix((np.ones(4 * f), (quads.ravel(), face)), (count, f))
    edges_at = sparse.csr_matrix((np.ones(2 * m), (edges.ravel(), np.repeat(np.arange(m), 2))), (count, m))
    n = np.asarray(faces_at.sum(1)).ravel()
    ends = np.asarray(edges_at @ (1 - shut)).ravel()
    kept, open_, inner = (n == 0) | (ends > 2), (ends > 0) & (ends <= 2), (n > 0) & (ends == 0)
    k = np.maximum(n, 1)
    old = (
        sparse.diags(kept + 0.5 * open_ + inner * (k - 3) / k)
        + sparse.diags(open_ / np.maximum(2 * ends, 1)) @ edges_at @ sparse.diags(1 - shut) @ halves
        + sparse.diags(inner / k**2) @ faces_at @ middles
        + sparse.diags(inner * 2 / k**2) @ edges_at @ halves
    )
    at, before = count + f + which.reshape(-1, 4), np.arange(count, count + f)
    new = np.stack([quads, at, np.repeat(before[:, None], 4, 1), np.roll(at, 1, 1)], 2).reshape(-1, 4)
    return sparse.vstack([old, middles, on_edges]).tocsr(), new


def triangles(quads):
    return np.concatenate([quads[:, [0, 1, 2]], quads[:, [0, 2, 3]]])


if __name__ == "__main__":
    # A cube grows round and stays about its middle; an open sheet keeps its straight edges.
    p = np.array([[x, y, z] for x in (-1, 1) for y in (-1, 1) for z in (-1, 1)], float)
    q = np.array([[0, 1, 3, 2], [4, 6, 7, 5], [0, 4, 5, 1], [2, 3, 7, 6], [0, 2, 6, 4], [1, 5, 7, 3]])
    m, q2 = finer(8, q)
    assert np.allclose(m.sum(1), 1) and len(q2) == 24 and m.shape == (26, 8)
    assert np.allclose((m @ p)[:8], p * 5 / 9) and np.allclose((m @ p).mean(0), 0)
    sheet = np.array([[x, y, 0] for y in range(3) for x in range(3)], float)
    m, q2 = finer(9, np.array([[a, a + 1, a + 4, a + 3] for a in (0, 1, 3, 4)]))
    assert np.allclose((m @ sheet)[1], sheet[1]) and np.isclose((m @ sheet)[:, 0].min(), 0)
