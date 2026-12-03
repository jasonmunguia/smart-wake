import unittest

import torch
from sequence_model import TemporalNet


class SequenceTests(unittest.TestCase):
    def test_future_cannot_change_past(self):
        torch.manual_seed(7)
        net = TemporalNet(5).eval()
        data = torch.randn(2, 5, 90)
        with torch.inference_mode():
            early = net(data[:, :, :60])
            data[:, :, 60:] += 100
            torch.testing.assert_close(early, net(data)[:, :, :60], rtol=1e-5, atol=1e-6)


if __name__ == "__main__":
    unittest.main()
