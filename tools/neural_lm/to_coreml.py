import sys, os, json, torch, numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from lm import LSTMLM, W
import coremltools as ct
import coremltools.optimize.coreml as cto
args = dict(a.split("=") for a in sys.argv[1:])
tag = args.get("tag", "lstm512"); H = int(args.get("hidden", 512)); E = int(args.get("emb", 128))
words = json.load(open(f"{W}/{tag}_vocab.json"))
m = LSTMLM(len(words), E, H)
if os.path.exists(f"{W}/{tag}.pt"): m.load_state_dict(torch.load(f"{W}/{tag}.pt"))
m.eval()
class Step(torch.nn.Module):
    """One step for a batch of B hypotheses: token ids -> log-probs, new state."""
    def __init__(s, m): super().__init__(); s.m = m
    def forward(s, tok, h, c):
        out, (h2, c2) = s.m(tok, (h, c))
        return torch.log_softmax(out[:, -1], -1), h2, c2
step = Step(m).eval()
B = 16
ex = (torch.zeros(B, 1, dtype=torch.long), torch.zeros(1, B, H), torch.zeros(1, B, H))
tr = torch.jit.trace(step, ex)
b = ct.RangeDim(1, 64, default=B)
ml = ct.convert(tr, inputs=[ct.TensorType("token", shape=(b, 1), dtype=np.int32),
                            ct.TensorType("h", shape=(1, b, H)), ct.TensorType("c", shape=(1, b, H))],
                outputs=[ct.TensorType("logprobs"), ct.TensorType("h_out"), ct.TensorType("c_out")],
                minimum_deployment_target=ct.target.iOS16, compute_precision=ct.precision.FLOAT16)
out = f"{W}/coreml"; os.makedirs(out, exist_ok=True)
ml.save(f"{out}/{tag}_fp16.mlpackage")
q = cto.linear_quantize_weights(ml, cto.OptimizationConfig(global_config=cto.OpLinearQuantizerConfig(mode="linear_symmetric", dtype="int8", granularity="per_channel")))
q.save(f"{out}/{tag}_int8.mlpackage")
# What the keyboard bundles (AkkharaKit/NeuralLM): the 8-bit model and its
# vocabulary, one word per line, line n = token id n. name=KhmerWordLSTM for
# the Khmer model (tools/khmer_lm).
if args.get("ship") == "1":
    name = args.get("name", "EnglishWordLSTM")
    kit = os.path.join(os.path.dirname(os.path.abspath(__file__)), "../../AkkharaKit/NeuralLM")
    os.makedirs(kit, exist_ok=True)
    import shutil
    shutil.rmtree(f"{kit}/{name}.mlpackage", ignore_errors=True)
    q.save(f"{kit}/{name}.mlpackage")
    open(f"{kit}/{name}_vocab.txt", "w").write("\n".join(words) + "\n")
